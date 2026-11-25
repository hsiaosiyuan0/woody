import Foundation

public enum LanguageToolInstaller {
    public enum InstallError: LocalizedError {
        case prerequisite(String), commandFailed(Int32, String), downloadFailed, missingExecutable
        public var errorDescription: String? {
            switch self {
            case .prerequisite(let text): return text
            case .commandFailed(let code, let text): return "Tool installation exited \(code): \(text)"
            case .downloadFailed: return "The language tool could not be downloaded. Check the connection and try again."
            case .missingExecutable: return "The downloaded package did not contain the expected native executable."
            }
        }
    }
    public static func install(_ kind: LanguageServerKind, onLog: ((String) -> Void)? = nil) async throws -> URL {
        let tools = LanguageServerLocator.toolsDirectory
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        switch kind {
        case .python:
            guard let python = LanguageServerLocator.findExecutable("python3") else {
                throw InstallError.prerequisite("Install Python 3.9+ or configure a Python executable before installing pylsp.")
            }
            let environment = tools.appendingPathComponent("python", isDirectory: true)
            onLog?("Creating an isolated Python language-service environment…\n")
            try await run(python, ["-m", "venv", environment.path], onLog: onLog)
            let executable = environment.appendingPathComponent("bin/python")
            try await run(executable, ["-m", "pip", "install", "--disable-pip-version-check", "python-lsp-server[rope,pyflakes,autopep8]==1.15.0", "debugpy==1.8.22"], onLog: onLog)
            return environment.appendingPathComponent("bin/pylsp")
        case .go:
            guard let go = LanguageServerLocator.findExecutable("go") else { throw InstallError.prerequisite("Install a Go toolchain before installing gopls.") }
            let bin = tools.appendingPathComponent("bin", isDirectory: true)
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            var environment = LanguageServerLocator.toolEnvironment; environment["GOBIN"] = bin.path
            try await run(go, ["install", "golang.org/x/tools/gopls@v0.24.0"], environment: environment, onLog: onLog)
            return bin.appendingPathComponent("gopls")
        case .typescript:
            #if arch(arm64)
            let architecture = "arm64"
            #else
            let architecture = "x64"
            #endif
            let version = "7.0.2"
            let package = "typescript-darwin-\(architecture)"
            let url = URL(string: "https://registry.npmjs.org/@typescript/\(package)/-/\(package)-\(version).tgz")!
            onLog?("Downloading native TypeScript \(version) (no Node runtime)…\n")
            let (download, response) = try await URLSession.shared.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw InstallError.downloadFailed }
            let stage = tools.appendingPathComponent(".typescript-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: stage); try? FileManager.default.removeItem(at: download) }
            try await run(URL(fileURLWithPath: "/usr/bin/tar"), ["-xzf", download.path, "-C", stage.path], onLog: onLog)
            let extracted = stage.appendingPathComponent("package", isDirectory: true)
            let binary = extracted.appendingPathComponent("lib/tsc")
            guard FileManager.default.isExecutableFile(atPath: binary.path) else { throw InstallError.missingExecutable }
            let destination = tools.appendingPathComponent("typescript", isDirectory: true)
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.moveItem(at: extracted, to: destination)
            let metadata: [String: String] = ["version": version, "source": url.absoluteString, "runtime": "native-go", "executable": "lib/tsc"]
            try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys]).write(to: destination.appendingPathComponent("woody-tool.json"), options: .atomic)
            onLog?("TypeScript installed at \(destination.path)\n")
            return destination.appendingPathComponent("lib/tsc")
        case .clangd:
            throw InstallError.prerequisite("clangd is supplied by LLVM or Xcode. Install Command Line Tools / LLVM, then choose the clangd executable.")
        case .sourcekit:
            throw InstallError.prerequisite("SourceKit-LSP is supplied by Xcode or a Swift toolchain. Install one, then choose its sourcekit-lsp executable.")
        case .custom:
            throw InstallError.prerequisite("This language server is installed and configured by its plugin.")
        }
    }

    /// Installation commands run on a utility thread; pipe output is bounded.
    private static func run(_ executable: URL, _ arguments: [String], environment: [String: String] = LanguageServerLocator.toolEnvironment,
                            onLog: ((String) -> Void)?) async throws {
        try await Task.detached(priority: .utility) {
            let process = Process(), stdout = Pipe(), stderr = Pipe(), capture = InstallationOutput()
            process.executableURL = executable; process.arguments = arguments; process.environment = environment
            process.standardOutput = stdout; process.standardError = stderr
            onLog?("$ \(executable.lastPathComponent) \(arguments.joined(separator: " "))\n")
            let collect: @Sendable (FileHandle) -> Void = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { handle.readabilityHandler = nil; return }
                let text = String(decoding: data, as: UTF8.self)
                capture.append(text); onLog?(text)
            }
            stdout.fileHandleForReading.readabilityHandler = collect
            stderr.fileHandleForReading.readabilityHandler = collect
            defer {
                stdout.fileHandleForReading.readabilityHandler = nil
                stderr.fileHandleForReading.readabilityHandler = nil
            }
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw InstallError.commandFailed(process.terminationStatus, capture.tail) }
        }.value
    }
}

private final class InstallationOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""
    var tail: String { lock.lock(); defer { lock.unlock() }; return value }
    func append(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        value += text
        if value.utf8.count > 16 * 1024 { value = String(value.suffix(8192)) }
    }
}

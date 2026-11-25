import Foundation

public enum DebugToolInstaller {
    public static let debugpyVersion = "1.8.22"
    public static var toolsDirectory: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Woody/Tools") }
    /// Shared with the managed Python LSP environment; the project interpreter is kept separate.
    public static var managedDebugpyPython: URL { toolsDirectory.appendingPathComponent("python/bin/python") }

    @discardableResult public static func install(_ kind: String, onLog: ((String) -> Void)? = nil) async throws -> URL {
        let env = TaskService.environment()
        switch kind {
        case "python", "debugpy", "woody.debugpy":
            let destination = managedDebugpyPython
            let root = destination.deletingLastPathComponent().deletingLastPathComponent()
            if !FileManager.default.isExecutableFile(atPath: destination.path) {
                guard let python = try TaskService.findExecutable("python3", environment: env) else { throw TaskServiceError.missingTool("Python 3.9+") }
                onLog?("Creating the isolated Woody Python tools environment…\n")
                try await run(python, ["-m", "venv", root.path], env: env, onLog: onLog)
            }
            onLog?("Installing debugpy \(debugpyVersion); project packages and interpreter stay unchanged.\n")
            try await run(destination.path, ["-m", "pip", "install", "--disable-pip-version-check", "debugpy==\(debugpyVersion)"], env: env, onLog: onLog)
            try await run(destination.path, ["-c", "import debugpy; print('debugpy ' + debugpy.__version__)"], env: env, onLog: onLog)
            return destination
        case "go", "dlv", "delve", "woody.delve":
            guard let go = try TaskService.findExecutable("go", environment: env) else { throw TaskServiceError.missingTool("Go toolchain") }
            let bin = toolsDirectory.appendingPathComponent("bin")
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            var installationEnv = env; installationEnv["GOBIN"] = bin.path
            onLog?("Installing native Delve v1.26.0…\n")
            try await run(go, ["install", "github.com/go-delve/delve/cmd/dlv@v1.26.0"], env: installationEnv, onLog: onLog)
            return bin.appendingPathComponent("dlv")
        default: throw TaskServiceError.configuration("Unknown debug tool: \(kind)")
        }
    }

    public static func pythonHasDebugpy(_ path: String) async -> Bool {
        guard FileManager.default.isExecutableFile(atPath: path) else { return false }
        let process = TaskProcess()
        let result = try? await process.run(.init(executable: path, arguments: ["-c", "import importlib.util; raise SystemExit(0 if importlib.util.find_spec('debugpy') else 1)"], directory: FileManager.default.homeDirectoryForCurrentUser, environment: TaskService.environment()))
        return result?.exitCode == 0
    }

    private static func run(_ executable: String, _ arguments: [String], env: [String: String], onLog: ((String) -> Void)?) async throws {
        let process = TaskProcess(); process.onOutput = onLog
        onLog?("$ \(executable) \(arguments.joined(separator: " "))\n")
        let result = try await process.run(.init(executable: executable, arguments: arguments, directory: FileManager.default.homeDirectoryForCurrentUser, environment: env))
        guard result.exitCode == 0 else { throw TaskServiceError.processFailed(executable, result.exitCode) }
    }
}

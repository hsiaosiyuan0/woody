import Foundation

public struct LanguageServerDescriptor {
    public var id: String
    public var kind: LanguageServerKind
    public var executable: URL
    public var arguments: [String]
    public var environment: [String: String]
    public var initializationOptions: [String: Any]
    public var settings: [String: Any]
    public init(kind: LanguageServerKind, executable: URL, arguments: [String] = [], environment: [String: String] = ProcessInfo.processInfo.environment,
                initializationOptions: [String: Any] = [:], settings: [String: Any] = [:], id: String? = nil) {
        self.id = id ?? kind.rawValue
        self.kind = kind; self.executable = executable; self.arguments = arguments; self.environment = environment
        self.initializationOptions = initializationOptions; self.settings = settings
    }
}

public struct LanguageToolStatus: Identifiable, Sendable {
    public var kind: LanguageServerKind
    public var executable: URL?
    public var detail: String
    public var id: String { kind.rawValue }
    public var available: Bool { executable != nil }
    public init(kind: LanguageServerKind, executable: URL?, detail: String) { self.kind = kind; self.executable = executable; self.detail = detail }
}

public struct LanguageServerLocator {
    public var overrides: [LanguageServerKind: String] = [:]
    public var extraResourceDirectories: [URL] = []
    public var pythonInterpreter: String?
    public init() {}
    public static var toolsDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Woody/Tools", isDirectory: true)
    }
    public static var toolEnvironment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extras = [toolsDirectory.appendingPathComponent("bin").path, "\(home)/.goenv/shims", "\(home)/go/bin", "\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        environment["PATH"] = ([environment["PATH"] ?? ""] + extras).joined(separator: ":")
        return environment
    }

    public func locate(_ kind: LanguageServerKind, workspaceRoot: URL) -> LanguageServerDescriptor? {
        let environment = Self.toolEnvironment
        var path: URL?
        let envName = "WOODY_" + kind.rawValue.uppercased().replacingOccurrences(of: "-", with: "_") + "_PATH"
        if let override = overrides[kind] ?? environment[envName], !override.isEmpty {
            let explicit = URL(fileURLWithPath: NSString(string: override).expandingTildeInPath)
            if isExecutable(explicit), kind != .typescript || isNativeExecutable(explicit) { path = explicit }
            else { return nil }
        }
        let name: String
        switch kind {
        case .clangd: name = "clangd"
        case .sourcekit: name = "sourcekit-lsp"
        case .python: name = "pylsp"
        case .go: name = "gopls"
        case .typescript: name = "tsc"
        case .custom: return nil
        }
        var resourceRoots = extraResourceDirectories
        if let root = Bundle.main.resourceURL {
            resourceRoots += [root.appendingPathComponent("Tools"), root.appendingPathComponent("tools"), root]
        }
        resourceRoots += [Self.toolsDirectory, workspaceRoot.appendingPathComponent(".woody/tools")]
        var candidates = [URL]()
        for root in resourceRoots {
            candidates += [root.appendingPathComponent("bin/\(name)"), root.appendingPathComponent(name)]
            if kind == .typescript {
                candidates += [root.appendingPathComponent("typescript/lib/tsc"), root.appendingPathComponent("typescript/bin/tsgo"), root.appendingPathComponent("typescript/bin/tsc"), root.appendingPathComponent("tsgo")]
            }
            if kind == .python { candidates.append(root.appendingPathComponent("python/bin/pylsp")) }
        }
        if kind == .python {
            candidates.insert(contentsOf: [workspaceRoot.appendingPathComponent(".venv/bin/pylsp"), workspaceRoot.appendingPathComponent("venv/bin/pylsp")], at: 0)
        }
        if path == nil { path = candidates.first { isExecutable($0) && (kind != .typescript || isNativeExecutable($0)) } }
        if path == nil && [.clangd, .sourcekit].contains(kind) { path = xcrun(name) }
        if path == nil {
            let names = kind == .typescript ? ["tsgo", "tsc"] : [name]
            for item in names {
                path = Self.findExecutable(item, environment: environment)
                if kind == .typescript, let candidate = path, !isNativeExecutable(candidate) { path = nil }
                if path != nil { break }
            }
        }
        guard let executable = path else { return nil }
        var descriptor = LanguageServerDescriptor(kind: kind, executable: executable, environment: environment)
        switch kind {
        case .clangd:
            descriptor.arguments = ["--background-index", "-j=2", "--header-insertion=never", "--log=error"]
            let candidates=[workspaceRoot,workspaceRoot.appendingPathComponent("build/debug"),workspaceRoot.appendingPathComponent("build"),workspaceRoot.appendingPathComponent(".woody/build")]
            if let build=candidates.first(where:{FileManager.default.fileExists(atPath:$0.appendingPathComponent("compile_commands.json").path)}) {
                descriptor.arguments.append("--compile-commands-dir=\(build.path)")
            }
            descriptor.initializationOptions = ["clangdFileStatus": true]
        case .sourcekit: break
        case .python:
            var jedi: [String: Any] = [:]
            let projectInterpreter = pythonInterpreter ?? [".venv/bin/python", "venv/bin/python"].map { workspaceRoot.appendingPathComponent($0).path }.first { FileManager.default.isExecutableFile(atPath: $0) }
            if let projectInterpreter { jedi["environment"] = projectInterpreter }
            descriptor.settings = ["pylsp": ["plugins": ["jedi": jedi, "pyflakes": ["enabled": true], "pycodestyle": ["enabled": false], "mccabe": ["enabled": false], "pylint": ["enabled": false], "rope_rename": ["enabled": true], "autopep8": ["enabled": true], "yapf": ["enabled": false]]]]
        case .go:
            descriptor.settings = ["gopls": ["directoryFilters": ["-.git", "-node_modules", "-build", "-.build"]]]
        case .typescript:
            descriptor.arguments = ["--lsp", "--stdio"]
            // The unified setting is consumed by native TS 7; the deprecated
            // typescript setting covers releases before that unification.
            // runExternalCode is a separate content-mapper switch, not ATA.
            descriptor.settings = [
                "js/ts": ["tsserver": ["automaticTypeAcquisition": ["enabled": false]]],
                "typescript": ["disableAutomaticTypeAcquisition": true]
            ]
            descriptor.initializationOptions = ["runExternalCode": false, "enableTelemetry": false,
                                                "userPreferences": descriptor.settings["js/ts"] ?? [:]]
            // Native TS must not discover a globally installed npm/node shim.
            descriptor.environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        case .custom: break
        }
        return descriptor
    }

    public func statuses(workspaceRoot: URL) -> [LanguageToolStatus] {
        LanguageServerKind.allCases.filter { $0 != .custom }.map { kind in
            let descriptor = locate(kind, workspaceRoot: workspaceRoot)
            return LanguageToolStatus(kind: kind, executable: descriptor?.executable,
                                      detail: descriptor?.executable.path ?? "Not installed — choose a path or Install")
        }
    }

    public static func findExecutable(_ name: String, environment: [String: String] = toolEnvironment) -> URL? {
        if name.hasPrefix("/") { let url = URL(fileURLWithPath: name); return FileManager.default.isExecutableFile(atPath: name) ? url : nil }
        for directory in (environment["PATH"] ?? "").split(separator: ":") {
            let candidate = URL(fileURLWithPath: String(directory)).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    private func isExecutable(_ url: URL) -> Bool { FileManager.default.isExecutableFile(atPath: url.path) }
    private func isNativeExecutable(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4), data.count == 4 else { return false }
        // Mach-O (including universal) or ELF. A node/npm shell shim is never accepted.
        let magic = [UInt8](data)
        return [[0xcf, 0xfa, 0xed, 0xfe], [0xce, 0xfa, 0xed, 0xfe], [0xfe, 0xed, 0xfa, 0xcf], [0xca, 0xfe, 0xba, 0xbe], [0xbe, 0xba, 0xfe, 0xca], [0x7f, 0x45, 0x4c, 0x46]].contains(magic)
    }
    private func xcrun(_ name: String) -> URL? {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["--find", name]
        process.standardOutput = output; process.standardError = Pipe()
        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let path = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let url = URL(fileURLWithPath: path)
            return process.terminationStatus == 0 && isExecutable(url) ? url : nil
        } catch { return nil }
    }
}

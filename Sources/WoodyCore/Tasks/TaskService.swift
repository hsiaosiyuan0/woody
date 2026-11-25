import Foundation

actor BuildResourcePool {
    static let shared = BuildResourcePool()
    private var owners: [String: (owner: String, count: Int)] = [:]
    func acquire(_ keys: [String], owner: String, cancelled: () -> Bool) async throws {
        while keys.contains(where: { owners[$0] != nil && owners[$0]?.owner != owner }) {
            if cancelled() { throw TaskServiceError.cancelled }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        for key in keys { owners[key] = (owner, (owners[key]?.count ?? 0) + 1) }
    }
    func release(_ keys: [String], owner: String) {
        for key in keys where owners[key]?.owner == owner {
            if let value = owners[key], value.count > 1 { owners[key] = (owner, value.count - 1) }
            else { owners.removeValue(forKey: key) }
        }
    }
}

public final class TaskService: @unchecked Sendable {
    public let workspace: URL
    public var onOutput: ((String) -> Void)?
    public var onTaskOutput: ((String, String, Bool) -> Void)?
    public var onState: ((TaskRunState) -> Void)?
    public var onDiagnostic: ((BuildDiagnostic) -> Void)?
    public var toolPaths: [String: String] = [:]
    public var idfRoot: URL?
    public var state: TaskRunState { lock.lock(); defer { lock.unlock() }; return _state }
    public var lastResult: BuildResult? { lock.lock(); defer { lock.unlock() }; return _lastResult }
    public var activeProcess: TaskProcess? { lock.lock(); defer { lock.unlock() }; return runningProcess }
    public typealias Provider = (TaskProviderContext) async throws -> ResolvedTaskPlan
    private let lock = NSLock()
    private var _state: TaskRunState = .idle
    private var _lastResult: BuildResult?
    private var runningProcess: TaskProcess?
    private var isCancelled = false
    private var isBusy = false
    private var providers: [String: Provider] = [:]
    private var idfEnvironment: (root: URL, env: [String: String])?

    public init(workspace: URL) { self.workspace = workspace.standardizedFileURL }
    public func registerProvider(id: String, resolver: @escaping Provider) { lock.lock(); providers[id] = resolver; lock.unlock() }
    public func unregisterProvider(id: String) { lock.lock(); providers.removeValue(forKey: id); lock.unlock() }
    private func setState(_ value: TaskRunState) { lock.lock(); _state = value; lock.unlock(); onState?(value) }
    private func beginRun() throws { try lock.withLock { guard !isBusy else { throw TaskServiceError.resourceBusy("another task is running") }; isBusy = true; isCancelled = false; _lastResult = nil } }
    private func endRun() { lock.withLock { isBusy = false; runningProcess = nil } }
    private func setRunningProcess(_ value: TaskProcess?) { lock.withLock { runningProcess = value } }
    private func storeResult(_ value: BuildResult) { lock.withLock { _lastResult = value } }
    private func registeredProvider(_ id: String) -> Provider? { lock.withLock { providers[id] } }
    private var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return isCancelled }
    public func cancel() { lock.lock(); isCancelled = true; let process = runningProcess; lock.unlock(); process?.cancel() }
    public func sendInput(_ text: String) { activeProcess?.sendInput(text) }
    public func sendInput(_ data: Data) { activeProcess?.sendInput(data) }
    public func resizeTerminal(rows: UInt16, columns: UInt16) { activeProcess?.resize(rows: rows, columns: columns) }

    public func tasks() throws -> [WorkspaceTask] {
        let file = workspace.appendingPathComponent(".woody/tasks.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return detectTasks() }
        let configuration = try JSONDecoder().decode(TaskConfiguration.self, from: Data(contentsOf: file))
        guard configuration.version == "1" else { throw TaskServiceError.configuration("Unsupported tasks.json version \(configuration.version)") }
        guard Set(configuration.tasks.map(\.id)).count == configuration.tasks.count else { throw TaskServiceError.configuration("Duplicate task IDs in tasks.json") }
        return configuration.tasks
    }

    public func detectTasks(currentFile: URL? = nil) -> [WorkspaceTask] {
        let fm = FileManager.default
        let exists: (String) -> Bool = { fm.fileExists(atPath: self.workspace.appendingPathComponent($0).path) }
        var result: [WorkspaceTask] = []
        let cmake = (try? String(contentsOf: workspace.appendingPathComponent("CMakeLists.txt"), encoding: .utf8)) ?? ""
        if exists("sdkconfig") || cmake.contains("IDF_PATH") {
            result += [
                WorkspaceTask(id: "esp.build", label: "ESP-IDF: Build", provider: .init(providerId: "woody.esp-idf")),
                WorkspaceTask(id: "esp.flash", label: "ESP-IDF: Flash", provider: .init(providerId: "woody.esp-idf", action: "flash"), dependsOn: ["esp.build"]),
                WorkspaceTask(id: "esp.monitor", label: "ESP-IDF: Serial Monitor", provider: .init(providerId: "woody.esp-idf", action: "monitor"), output: "pty"),
                WorkspaceTask(id: "esp.menuconfig", label: "ESP-IDF: Menuconfig", provider: .init(providerId: "woody.esp-idf", action: "menuconfig"), output: "pty"),
                WorkspaceTask(id: "esp.configure", label: "ESP-IDF: Reconfigure", provider: .init(providerId: "woody.esp-idf", action: "reconfigure"))
            ]
        } else if exists("CMakeLists.txt") {
            result += [WorkspaceTask(id: "build.native", label: "CMake: Build Debug", provider: .init(providerId: "woody.cmake")), WorkspaceTask(id: "cmake.configure", label: "CMake: Configure", provider: .init(providerId: "woody.cmake", action: "configure")), WorkspaceTask(id: "cmake.clean", label: "CMake: Clean", provider: .init(providerId: "woody.cmake", action: "clean"))]
        }
        if exists("Package.swift") { result.append(WorkspaceTask(id: "build.swift", label: "SwiftPM: Build Debug", provider: .init(providerId: "woody.swiftpm"))) }
        if exists("go.mod") || exists("go.work") { result.append(WorkspaceTask(id: "build.go", label: "Go: Build for Debugging", provider: .init(providerId: "woody.go"))) }
        if exists("tsconfig.json") { result.append(WorkspaceTask(id: "build.typescript", label: "TypeScript: Build (native)", provider: .init(providerId: "woody.typescript"))) }
        if let file = currentFile {
            switch file.pathExtension.lowercased() {
            case "c", "cc", "cpp", "cxx", "swift":
                if result.isEmpty { result.append(WorkspaceTask(id: "build.file", label: "Build \(file.lastPathComponent)", provider: .init(providerId: "woody.single-file"))) }
            case "py":
                result += [WorkspaceTask(id: "python.check", label: "Python: Check Current File", provider: .init(providerId: "woody.python", action: "check")), WorkspaceTask(id: "python.run", label: "Python: Run Current File", provider: .init(providerId: "woody.python", action: "run"), output: "pty")]
            default: break
            }
        }
        return result
    }

    @discardableResult public func run(taskID: String, currentFile: URL? = nil, device: String? = nil, resourceScope: String? = nil) async throws -> BuildResult {
        var all = try tasks()
        if !all.contains(where: { $0.id == taskID }) { all += detectTasks(currentFile: currentFile).filter { task in !all.contains { $0.id == task.id } } }
        guard let task = all.first(where: { $0.id == taskID }) else { throw TaskServiceError.configuration("Task not found: \(taskID)") }
        return try await run(task: task, dependencies: all, currentFile: currentFile, device: device, resourceScope: resourceScope)
    }

    @discardableResult public func run(task: WorkspaceTask, dependencies: [WorkspaceTask] = [], currentFile: URL? = nil, device: String? = nil, resourceScope: String? = nil) async throws -> BuildResult {
        try beginRun()
        defer { endRun() }
        let runID = UUID().uuidString
        let resourceOwner = resourceScope ?? runID
        var taskMap: [String: WorkspaceTask] = [:]
        for candidate in dependencies { taskMap[candidate.id] = candidate }; taskMap[task.id] = task
        var order: [WorkspaceTask] = [], visiting = Set<String>(), visited = Set<String>()
        func visit(_ id: String) throws {
            guard let current = taskMap[id] else { throw TaskServiceError.configuration("Missing dependency \(id)") }
            if visited.contains(id) { return }
            guard !visiting.contains(id) else { throw TaskServiceError.configuration("Task dependency cycle at \(id)") }
            visiting.insert(id)
            for dependency in current.dependsOn ?? [] { try visit(dependency) }
            visiting.remove(id); visited.insert(id); order.append(current)
        }
        do {
            try visit(task.id)
            var artifacts: [BuildArtifact] = []
            for current in order {
                if cancelled || Task.isCancelled { throw TaskServiceError.cancelled }
                setState(.resolving(current.label))
                let env = Self.environment()
                let context = TaskProviderContext(runID: runID, taskID: current.id, workspace: workspace, currentFile: currentFile, selectedDevice: device, environment: env, request: current.providerTask ?? .init(providerId: "process"))
                let plan = try await resolve(current, context: context, previousArtifacts: artifacts)
                let explicit = try (current.resourceLocks ?? []).map { try expand($0.key, file: currentFile, device: device, artifacts: artifacts) }
                let resources = Array(Set(plan.resourceKeys + explicit)).sorted()
                setState(.waiting(current.label))
                try await BuildResourcePool.shared.acquire(resources, owner: resourceOwner, cancelled: { self.cancelled })
                do {
                    for var spec in plan.processes {
                        if cancelled || Task.isCancelled { throw TaskServiceError.cancelled }
                        if let env = current.env {
                            for (key, value) in env { if let value { spec.environment[key] = try expand(value, file: currentFile, device: device, artifacts: artifacts) } else { spec.environment.removeValue(forKey: key) } }
                        }
                        setState(.running(current.label))
                        let commandText="$ \(spec.executable) \(spec.arguments.map(Self.displayArgument).joined(separator: " "))\n"
                        onOutput?(commandText);onTaskOutput?(current.id,commandText,false)
                        let process = TaskProcess()
                        var partial = ""
                        process.onOutput = { [weak self] chunk in
                            guard let self else { return }
                            self.onOutput?(chunk);self.onTaskOutput?(current.id,chunk,spec.usePTY); partial += chunk
                            while let newline = partial.firstIndex(of: "\n") {
                                let line = String(partial[..<newline]); partial.removeSubrange(...newline)
                                self.parseDiagnostic(line, taskID: current.id, directory: spec.directory)
                            }
                            if partial.utf8.count > 1024 * 1024 { partial = String(partial.suffix(4096)) }
                        }
                        setRunningProcess(process)
                        let result = try await process.run(spec)
                        setRunningProcess(nil)
                        if !partial.isEmpty { parseDiagnostic(partial, taskID: current.id, directory: spec.directory) }
                        guard result.exitCode == 0 else { throw TaskServiceError.processFailed(current.label, result.exitCode) }
                    }
                    var paths = plan.artifactPaths
                    if current.providerTask?.providerId == "woody.cmake" { paths += cmakeArtifacts(task: current) }
                    if current.providerTask?.providerId == "woody.swiftpm" { paths += try await swiftArtifacts(task: current) }
                    if current.providerTask?.providerId == "woody.esp-idf" { paths += idfArtifacts(task: current) }
                    let config = current.providerTask?.buildConfiguration ?? "debug"
                    for path in paths where FileManager.default.fileExists(atPath: path.url.path) {
                        let artifact = BuildArtifact(runID: runID, taskID: current.id, role: path.role, kind: path.kind, url: path.url, toolchain: current.toolchainId ?? current.providerTask?.providerId ?? "custom", configuration: config, debuggable: path.role == "executable" || path.role == "symbols")
                        if !artifacts.contains(where: { $0.taskId == artifact.taskId && $0.role == artifact.role && $0.uri == artifact.uri }) { artifacts.append(artifact) }
                    }
                    await BuildResourcePool.shared.release(resources, owner: resourceOwner)
                } catch {
                    await BuildResourcePool.shared.release(resources, owner: resourceOwner); throw error
                }
            }
            let result = BuildResult(runID: runID, artifacts: artifacts)
            storeResult(result)
            let success="\n✓ \(task.label) completed · exit 0\n"
            setState(.succeeded(task.label));onOutput?(success);onTaskOutput?(task.id,success,false)
            return result
        } catch {
            if cancelled || Task.isCancelled || (error as? TaskServiceError).map({ if case .cancelled = $0 { return true }; return false }) == true { setState(.cancelled);onOutput?("\nTask cancelled.\n");onTaskOutput?(task.id,"\nTask cancelled.\n",false);throw TaskServiceError.cancelled }
            let failure="\n✗ \(error.localizedDescription)\n";setState(.failed(error.localizedDescription));onOutput?(failure);onTaskOutput?(task.id,failure,false);throw error
        }
    }

    private func resolve(_ task: WorkspaceTask, context: TaskProviderContext, previousArtifacts: [BuildArtifact]) async throws -> ResolvedTaskPlan {
        if task.kind == "process" {
            guard let command = task.command else { throw TaskServiceError.configuration("Process task has no command") }
            let executable = try expand(command, file: context.currentFile, device: context.selectedDevice, artifacts: previousArtifacts)
            let args = try (task.args ?? []).map { try expand($0, file: context.currentFile, device: context.selectedDevice, artifacts: previousArtifacts) }
            let cwd = try expand(task.cwd ?? workspace.path, file: context.currentFile, device: context.selectedDevice, artifacts: previousArtifacts)
            let path = try tool(executable)
            return .init(processes: [.init(executable: path, arguments: args, directory: URL(fileURLWithPath: cwd), environment: context.environment, usePTY: task.output == "pty")])
        }
        guard let request = task.providerTask else { throw TaskServiceError.configuration("Provider task has no providerTask") }
        let custom = registeredProvider(request.providerId)
        if let custom { return try await custom(context) }
        let options = request.options ?? [:]
        let configuration = request.buildConfiguration ?? "debug"
        let buildDir = directory(options["buildDirectory"]?.string ?? (request.providerId == "woody.esp-idf" ? "build" : "build/\(configuration)"))
        let spec: (String, [String], Bool) throws -> TaskProcessSpecification = { name, args, pty in
            .init(executable: try self.tool(name), arguments: args, directory: self.workspace, environment: context.environment, usePTY: pty)
        }
        switch request.providerId {
        case "woody.cmake":
            let cmake = try tool("cmake")
            let query = buildDir.appendingPathComponent(".cmake/api/v1/query")
            try FileManager.default.createDirectory(at: query, withIntermediateDirectories: true)
            try Data().write(to: query.appendingPathComponent("codemodel-v2"))
            var configure = ["-S", workspace.path, "-B", buildDir.path, "-DCMAKE_BUILD_TYPE=\(configuration.lowercased() == "release" ? "Release" : "Debug")", "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON"]
            if let preset = options["preset"]?.string { configure = ["--preset", preset, "-B", buildDir.path, "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON"] }
            else if (try? tool("ninja")) != nil { configure += ["-G", "Ninja"] }
            var processes: [TaskProcessSpecification] = []
            if request.action == "configure" || !FileManager.default.fileExists(atPath: buildDir.appendingPathComponent("CMakeCache.txt").path) || !FileManager.default.fileExists(atPath: buildDir.appendingPathComponent(".cmake/api/v1/reply").path) {
                processes.append(.init(executable: cmake, arguments: configure, directory: workspace, environment: context.environment))
            }
            if request.action != "configure" {
                var args = ["--build", buildDir.path, "--config", configuration.lowercased() == "release" ? "Release" : "Debug"]
                if request.action == "clean" { args += ["--target", "clean"] }
                else if let target = request.target { args += ["--target", target] }
                args += ["--parallel", String(min(ProcessInfo.processInfo.activeProcessorCount, 8))]
                processes.append(.init(executable: cmake, arguments: args, directory: workspace, environment: context.environment))
            }
            return .init(processes: processes, resourceKeys: ["buildDir:\(buildDir.path)"])
        case "woody.swiftpm":
            var args = ["build", "-c", configuration, "--jobs", String(min(ProcessInfo.processInfo.activeProcessorCount, 8))]
            if request.action == "test" { args[0] = "test" }
            if request.action == "clean" { args = ["package", "clean"] }
            if let target = request.target { args += ["--product", target] }
            return .init(processes: [try spec("swift", args, false)], resourceKeys: ["buildDir:\(workspace.appendingPathComponent(".build").path)"])
        case "woody.go":
            if request.action == "test" { return .init(processes: [try spec("go", ["test", "./..."], false)]) }
            if request.action == "run" { return .init(processes: [try spec("go", ["run", request.target ?? "."], true)]) }
            let outDir = workspace.appendingPathComponent(".woody/build/go")
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            let output = outDir.appendingPathComponent("app")
            var args = ["build", "-o", output.path]
            if configuration != "release" { args += ["-gcflags=all=-N -l"] }
            args.append(request.target ?? ".")
            return .init(processes: [try spec("go", args, false)], artifactPaths: [("executable", "executable", output)], resourceKeys: ["buildDir:\(outDir.path)"])
        case "woody.python":
            guard let file = context.currentFile ?? request.target.map({ directory($0) }) else { throw TaskServiceError.configuration("Open a Python file to run/check") }
            let python = selectedPython()
            let args = request.action == "run" ? [file.path] : ["-m", "py_compile", file.path]
            return .init(processes: [try spec(python, args, request.action == "run")])
        case "woody.typescript":
            let executable = try nativeTypeScript()
            return .init(processes: [.init(executable: executable, arguments: ["-p", options["project"]?.string ?? "tsconfig.json"], directory: workspace, environment: context.environment)], resourceKeys: ["typescript:\(workspace.path)"])
        case "woody.single-file":
            guard let file = context.currentFile else { throw TaskServiceError.configuration("No source file selected") }
            let outDir = workspace.appendingPathComponent(".woody/build/files")
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            let output = outDir.appendingPathComponent(file.deletingPathExtension().lastPathComponent)
            let compiler = file.pathExtension == "swift" ? "swiftc" : (file.pathExtension == "c" ? "clang" : "clang++")
            return .init(processes: [try spec(compiler, ["-g", "-O0", file.path, "-o", output.path], false)], artifactPaths: [("executable", "executable", output)], resourceKeys: ["buildDir:\(outDir.path)"])
        case "woody.esp-idf":
            let env = try await environmentForIDF()
            let selectedRoot = idfRoot ?? env["IDF_PATH"].map { URL(fileURLWithPath: $0) }
            guard let root = selectedRoot else { throw TaskServiceError.configuration("Select an ESP-IDF installation in Toolchains (IDF_PATH)") }
            let python = try Self.findExecutable("python", environment: env) ?? Self.findExecutable("python3", environment: env)
            guard let python else { throw TaskServiceError.missingTool("ESP-IDF Python environment") }
            var args = [root.appendingPathComponent("tools/idf.py").path, "-B", buildDir.path]
            let device = options["deviceId"]?.string.flatMap { $0 == "${selectedDevice}" ? context.selectedDevice : $0 } ?? context.selectedDevice
            if request.action == "flash" || request.action == "monitor" {
                guard let device, !device.isEmpty else { throw TaskServiceError.configuration("Select a serial device before \(request.action)") }
                args += ["-p", device]
            }
            let action = request.action == "configure" ? "reconfigure" : request.action
            args.append(action)
            if action == "set-target" { guard let target = request.target else { throw TaskServiceError.configuration("Select an ESP target") }; args.append(target) }
            var resources = ["buildDir:\(buildDir.path)"]
            if let device, action == "flash" || action == "monitor" { resources.append("serial:\(device)") }
            if let device, action == "flash" { resources.append("target-write:\(device)") }
            let process = TaskProcessSpecification(executable: python, arguments: args, directory: workspace, environment: env, usePTY: action == "monitor" || action == "menuconfig")
            return .init(processes: [process], resourceKeys: resources)
        default: throw TaskServiceError.configuration("Build provider not registered: \(request.providerId)")
        }
    }

    private func cmakeArtifacts(task: WorkspaceTask) -> [(String, String, URL)] {
        guard task.providerTask?.action == "build" else { return [] }
        let options = task.providerTask?.options ?? [:]
        let build = directory(options["buildDirectory"]?.string ?? "build/\(task.providerTask?.buildConfiguration ?? "debug")")
        let reply = build.appendingPathComponent(".cmake/api/v1/reply")
        let files = ((try? FileManager.default.contentsOfDirectory(at: reply, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).sorted { ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) > ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        guard let modelURL = files.first(where: { $0.lastPathComponent.hasPrefix("codemodel-v2-") }), let model = Self.readObject(modelURL), let configs = model["configurations"] as? [[String: Any]] else { return [] }
        var result: [(String, String, URL)] = []
        for configuration in configs.prefix(1) {
            for target in configuration["targets"] as? [[String: Any]] ?? [] {
                if let requested = task.providerTask?.target, requested != target["name"] as? String { continue }
                guard let name = target["jsonFile"] as? String, let object = Self.readObject(reply.appendingPathComponent(name)), object["type"] as? String == "EXECUTABLE" else { continue }
                for artifact in object["artifacts"] as? [[String: Any]] ?? [] {
                    guard let path = artifact["path"] as? String else { continue }
                    let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : build.appendingPathComponent(path)
                    result.append(("executable", "executable", url))
                }
            }
        }
        let commands = build.appendingPathComponent("compile_commands.json")
        if FileManager.default.fileExists(atPath: commands.path) { result.append(("compileCommands", "compileCommands", commands)) }
        return result
    }

    private func swiftArtifacts(task: WorkspaceTask) async throws -> [(String, String, URL)] {
        guard task.providerTask?.action == "build" else { return [] }
        let process = TaskProcess()
        let result = try await process.run(.init(executable: try tool("swift"), arguments: ["build", "-c", task.providerTask?.buildConfiguration ?? "debug", "--show-bin-path"], directory: workspace, environment: Self.environment()))
        guard result.exitCode == 0, let path = result.output.split(separator: "\n").last else { return [] }
        let dir = URL(fileURLWithPath: String(path))
        let candidates = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        return candidates.filter { url in
            (task.providerTask?.target == nil || task.providerTask?.target == url.lastPathComponent) && FileManager.default.isExecutableFile(atPath: url.path) && ((try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true) && url.pathExtension.isEmpty
        }.map { ("executable", "executable", $0) }
    }

    private func idfArtifacts(task: WorkspaceTask) -> [(String, String, URL)] {
        guard ["build", "flash", "reconfigure"].contains(task.providerTask?.action ?? "") else { return [] }
        let build = directory(task.providerTask?.options?["buildDirectory"]?.string ?? "build")
        var result: [(String, String, URL)] = []
        let canPublishFirmware = ["build", "flash"].contains(task.providerTask?.action ?? "")
        if canPublishFirmware, let object = Self.readObject(build.appendingPathComponent("project_description.json")), let elf = object["app_elf"] as? String {
            let url = elf.hasPrefix("/") ? URL(fileURLWithPath: elf) : build.appendingPathComponent(elf)
            result += [("symbols", "symbols", url), ("firmware", "firmware", url)]
        } else if canPublishFirmware {
            for elf in (try? FileManager.default.contentsOfDirectory(at: build, includingPropertiesForKeys: nil)) ?? [] where elf.pathExtension == "elf" { result += [("symbols", "symbols", elf), ("firmware", "firmware", elf)] }
        }
        for (file, role, kind) in [("compile_commands.json", "compileCommands", "compileCommands"), ("flasher_args.json", "flashArguments", "other")] {
            let url = build.appendingPathComponent(file); if FileManager.default.fileExists(atPath: url.path) { result.append((role, kind, url)) }
        }
        return result
    }

    public func environmentForIDF() async throws -> [String: String] {
        let current = Self.environment()
        guard let root = idfRoot ?? current["IDF_PATH"].map({ URL(fileURLWithPath: $0) }) else { throw TaskServiceError.configuration("ESP-IDF path is not configured") }
        if let cached = idfEnvironment, cached.root == root { return cached.env }
        let export = root.appendingPathComponent("export.sh")
        guard FileManager.default.fileExists(atPath: export.path) else { throw TaskServiceError.configuration("No export.sh in selected ESP-IDF installation") }
        let process = TaskProcess()
        let spec = TaskProcessSpecification(executable: "/bin/zsh", arguments: ["-c", "source \"$1\" >/dev/null 2>&1 && /usr/bin/env -0", "woody-idf", export.path], directory: root, environment: current)
        let result = try await process.run(spec)
        guard result.exitCode == 0 else { throw TaskServiceError.configuration("ESP-IDF export.sh failed; install its Python and compiler tools first") }
        var env: [String: String] = [:]
        for pair in result.output.split(separator: "\0") { if let index = pair.firstIndex(of: "=") { env[String(pair[..<index])] = String(pair[pair.index(after: index)...]) } }
        env["IDF_PATH"] = root.path; idfEnvironment = (root, env); return env
    }

    public func expand(_ value: String, file: URL?, device: String?, artifacts: [BuildArtifact]) throws -> String {
        var result = value.replacingOccurrences(of: "${workspaceFolder}", with: workspace.path)
        if result.contains("${file}") { guard let file else { throw TaskServiceError.configuration("No active file for ${file}") }; result = result.replacingOccurrences(of: "${file}", with: file.path) }
        if result.contains("${selectedDevice}") { guard let device, !device.isEmpty else { throw TaskServiceError.configuration("Select a serial device") }; result = result.replacingOccurrences(of: "${selectedDevice}", with: device) }
        let regex = try NSRegularExpression(pattern: #"\$\{artifact:([^:}]+):([^}]+)\}"#)
        for match in regex.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed() {
            guard let taskRange = Range(match.range(at: 1), in: result), let roleRange = Range(match.range(at: 2), in: result), let whole = Range(match.range, in: result) else { continue }
            let matching = artifacts.filter { $0.taskId == String(result[taskRange]) && $0.role == String(result[roleRange]) }
            guard matching.count == 1, let url = matching[0].url else { throw TaskServiceError.configuration("Artifact reference requires exactly one successful current-run result: \(result[whole])") }
            result.replaceSubrange(whole, with: url.path)
        }
        if result.contains("${") { throw TaskServiceError.configuration("Unresolved task variable in \(result)") }
        return result
    }

    public func tool(_ name: String) throws -> String {
        if let path = toolPaths[name], FileManager.default.isExecutableFile(atPath: path) { return path }
        if let path = try Self.findExecutable(name, environment: Self.environment()) { return path }
        throw TaskServiceError.missingTool(name)
    }
    public func selectedPython() -> String {
        if let path = toolPaths["python"] { return path }
        for name in [".venv/bin/python", "venv/bin/python"] { let path = workspace.appendingPathComponent(name).path; if FileManager.default.isExecutableFile(atPath: path) { return path } }
        return "python3"
    }
    private func nativeTypeScript() throws -> String {
        let candidates = [toolPaths["typescript"] ?? toolPaths["tsc"], ProcessInfo.processInfo.environment["WOODY_TYPESCRIPT"], Bundle.main.resourceURL?.appendingPathComponent("Tools/tsc").path, Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("tsc").path, try? tool("tsgo")].compactMap { $0 }
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) { return path }
        throw TaskServiceError.missingTool("native TypeScript executable (set typescript tool path)")
    }
    private func directory(_ path: String) -> URL { path.hasPrefix("/") ? URL(fileURLWithPath: path) : workspace.appendingPathComponent(path) }
    private static func readObject(_ file: URL) -> [String: Any]? { (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
    public static func environment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let defaults = ["\(home)/Library/Application Support/Woody/Tools/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.goenv/shims", "\(home)/go/bin", "\(home)/.local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        env["PATH"] = ((env["PATH"] ?? "").split(separator: ":").map(String.init) + defaults).uniqued().joined(separator: ":")
        return env
    }
    public static func findExecutable(_ name: String, environment: [String: String]) throws -> String? {
        let fm = FileManager.default
        if name.contains("/") { return fm.isExecutableFile(atPath: name) ? name : nil }
        for directory in (environment["PATH"] ?? "").split(separator: ":") { let path = "\(directory)/\(name)"; if fm.isExecutableFile(atPath: path) { return path } }
        return nil
    }
    private static func displayArgument(_ value: String) -> String { value.contains(where: \.isWhitespace) ? "\"\(value)\"" : value }
    private func parseDiagnostic(_ line: String, taskID: String, directory: URL) {
        let pattern = #"^(.+?):([0-9]+):(?:([0-9]+):)?\s*(?:(error|warning|note|fatal error):\s*)?(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern), let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return }
        func group(_ number: Int) -> String? { Range(match.range(at: number), in: line).map { String(line[$0]) } }
        guard let path = group(1), let lineNumber = group(2).flatMap(Int.init) else { return }
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : directory.appendingPathComponent(path)
        onDiagnostic?(.init(url: url, line: max(0, lineNumber - 1), column: max(0, (group(3).flatMap(Int.init) ?? 1) - 1), severity: group(4) ?? "error", message: group(5) ?? line, taskID: taskID))
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] { var seen = Set<Element>(); return filter { seen.insert($0).inserted } }
}

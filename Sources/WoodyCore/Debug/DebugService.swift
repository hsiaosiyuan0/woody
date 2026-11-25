import Foundation
import Darwin

public final class DebugService: @unchecked Sendable {
    public var onEvent: ((String, [String: Any]) -> Void)?
    public var onOutput: ((String) -> Void)?
    public var onTerminalOutput: ((String) -> Void)?
    public var onTerminalStarted: ((Int32) -> Void)?
    public var onBreakpointsUpdated: ((String,[Int],[SourceBreakpoint]) -> Void)?
    public var onState: ((DebugSessionState) -> Void)?
    public var adapterPath: String?
    public var selectedDevice: String?
    public var boardConfiguration: String?
    public var state: DebugSessionState { lock.withLock { _state } }
    public var active: Bool { state != .inactive && state != .failed }
    public var threadID: Int { lock.withLock { _threadID } }
    public var capabilities: [String: Any] { lock.withLock { _capabilities } }
    public let taskService: TaskService?
    public typealias AdapterFactory = (LaunchConfiguration, URL, String?) async throws -> DebugAdapterDescriptor
    private let lock = NSLock()
    private var client: DAPClient?
    private var _state: DebugSessionState = .inactive
    private var _threadID = 1
    private var _capabilities: [String: Any] = [:]
    private var factories: [String: AdapterFactory] = [:]
    private var ownedProcesses: [TaskProcess] = []
    private var terminalProcesses: [TaskProcess] = []
    private var currentRequest = "launch"
    private var resourceOwner: String?
    private var resourceKeys: [String] = []
    private var stopping = false
    private var userStopped = false
    private var initializationSignal: DebugSignal?
    public init(taskService: TaskService? = nil) { self.taskService = taskService }
    public func registerAdapter(id: String, factory: @escaping AdapterFactory) { lock.withLock { factories[id] = factory } }
    public func unregisterAdapter(id: String) { _ = lock.withLock { factories.removeValue(forKey: id) } }
    private func setState(_ state: DebugSessionState) { lock.withLock { _state = state }; onState?(state) }

    /// Breakpoint lines and returned stack frame positions are ONE-based DAP positions.
    public func start(configuration: LaunchConfiguration, workspace: URL, breakpoints: [String: [Int]] = [:], currentFile: URL? = nil) async throws {
        guard !active else { throw DebugServiceError.configuration("Stop the current debug session first") }
        lock.withLock { stopping = false; userStopped = false; currentRequest = configuration.request; _threadID = 1 }
        setState(.starting)
        let initialized = DebugSignal()
        lock.withLock { initializationSignal = initialized }
        let service = taskService ?? TaskService(workspace: workspace)
        let device = configuration.deviceId.flatMap { $0 == "${selectedDevice}" ? selectedDevice : $0 } ?? selectedDevice
        do {
            if configuration.type == "woody.esp-gdb" {
                let owner = UUID().uuidString
                let probe = configuration.adapterConfig?["probeId"]?.string ?? configuration.adapterConfig?["openOcdConfig"]?.string ?? boardConfiguration ?? "selected-probe"
                var keys = ["jtag:\(probe)"]
                if let device { keys.append("target-write:\(device)") }
                try await BuildResourcePool.shared.acquire(keys, owner: owner, cancelled: { self.lock.withLock { self.stopping } })
                lock.withLock { resourceOwner = owner; resourceKeys = keys }
            }
            var result: BuildResult?
            if let prelaunch = configuration.preLaunchTask {
                result = try await service.run(taskID: prelaunch, currentFile: currentFile, device: device, resourceScope: lock.withLock { resourceOwner })
            }
            var program: String?
            if let value = configuration.program {
                program = try service.expand(value, file: currentFile, device: device, artifacts: result?.artifacts ?? [])
            } else if let path = result?.executable?.path { program = path }
            else if configuration.type == "woody.debugpy", let currentFile { program = currentFile.path }
            if let program, !FileManager.default.fileExists(atPath: program), configuration.request == "launch" { throw DebugServiceError.configuration("Debug program does not exist: \(program)") }
            if configuration.request == "launch", program == nil, configuration.adapterConfig?["module"] == nil { throw DebugServiceError.configuration("Choose a program or a build task that produces an executable") }
            let custom = lock.withLock { factories[configuration.type] }
            let descriptor: DebugAdapterDescriptor
            if let custom { descriptor = try await custom(configuration, workspace, program) }
            else { descriptor = try await resolveAdapter(configuration, workspace: workspace, program: program, service: service) }
            let dap = DAPClient()
            dap.onOutput = { [weak self] output in self?.onOutput?(output) }
            dap.onEvent = { [weak self, weak dap] event, body in
                guard let self, let dap, self.lock.withLock({ self.client === dap }) else { return }
                if event == "initialized" { initialized.signal() }
                if event == "stopped" { self.lock.withLock { self._threadID = body["threadId"] as? Int ?? 1 }; self.setState(.stopped) }
                if event == "continued" { self.setState(.running) }
                if event == "terminated" { Task { await self.finishSession() } }
                if event == "exited", let code = body["exitCode"] as? Int { self.onOutput?("\nTarget exited: \(code)\n") }
                self.onEvent?(event, body)
            }
            dap.onClosed = { [weak self, weak dap] error in
                guard let self, let dap, self.lock.withLock({ self.client === dap }) else { return }
                if let error, !self.lock.withLock({ self.stopping }) { self.onOutput?(error.localizedDescription + "\n") }
                Task { await self.finishSession() }
            }
            dap.onRequest = { [weak self] command, arguments in
                guard let self else { throw DebugServiceError.disconnected }
                if command == "runInTerminal" { return try await self.runInTerminal(arguments, workspace: workspace) }
                throw DebugServiceError.configuration("Adapter requested unsupported operation \(command)")
            }
            lock.withLock { client = dap }
            try await dap.connect(descriptor.transport)
            let cap = try await dap.request("initialize", arguments: ["clientID": "woody", "clientName": "Woody", "adapterID": configuration.type, "pathFormat": "path", "linesStartAt1": true, "columnsStartAt1": true, "supportsVariableType": true, "supportsVariablePaging": true, "supportsRunInTerminalRequest": true, "supportsProgressReporting": true, "supportsMemoryReferences": false])
            lock.withLock { _capabilities = cap }
            // launch may wait for configurationDone; configure in parallel with its response.
            let launched = Task {
                do { return try await dap.request(configuration.request, arguments: descriptor.arguments, timeout: 45) }
                catch { initialized.reject(error); throw error }
            }
            try await initialized.wait(timeout: 25)
            for (path, lines) in breakpoints { _ = try await setBreakpoints(path: path, lines: lines) }
            _ = try? await dap.request("setExceptionBreakpoints", arguments: ["filters": []])
            if cap["supportsConfigurationDoneRequest"] as? Bool == true { _ = try await dap.request("configurationDone") }
            _ = try await launched.value
            lock.withLock { initializationSignal = nil }
            if state == .starting { setState(.running) }
        } catch {
            let wasCancelled = lock.withLock { userStopped } || error is CancellationError || (error as? TaskServiceError).map { if case .cancelled = $0 { return true }; return false } == true
            if wasCancelled { await finishSession(); return }
            onOutput?("Debug launch failed: \(error.localizedDescription)\n")
            await finishSession(); setState(.failed); throw error
        }
    }

    private func resolveAdapter(_ configuration: LaunchConfiguration, workspace: URL, program: String?, service: TaskService) async throws -> DebugAdapterDescriptor {
        var args = (configuration.adapterConfig ?? [:]).mapValues(\.any)
        for key in ["executable", "gdb", "openOcd", "openOcdConfig", "openOcdScripts", "gdbPort"] { args.removeValue(forKey: key) }
        if let program { args["program"] = program }
        args["cwd"] = try service.expand(configuration.cwd ?? workspace.path, file: program.map { URL(fileURLWithPath: $0) }, device: selectedDevice, artifacts: [])
        args["args"] = configuration.args ?? []
        args["stopOnEntry"] = configuration.stopOnEntry ?? false
        if let env = configuration.env { args["env"] = env.mapValues { $0 as Any } }
        switch configuration.type {
        case "woody.lldb":
            let explicit = configuration.adapterConfig?["executable"]?.string ?? service.toolPaths["lldb-dap"]
            let path: String
            if let explicit { path = explicit } else { path = try await findLLDB(service: service) }
            if configuration.console == "integratedTerminal" || configuration.console == "externalTerminal" { args["runInTerminal"] = true }
            return .init(transport: .stdio(.init(executable: URL(fileURLWithPath: path), workingDirectory: workspace, environment: TaskService.environment())), arguments: args)
        case "woody.debugpy":
            let python = try service.tool(service.selectedPython())
            let candidates = [service.toolPaths["debugpy-python"], python, DebugToolInstaller.managedDebugpyPython.path].compactMap { $0 }
            var adapterPython: String?
            for candidate in candidates {
                if await DebugToolInstaller.pythonHasDebugpy(candidate) { adapterPython = candidate; break }
            }
            guard let adapterPython else { throw TaskServiceError.missingTool("debugpy — choose Install Python Debugger in Toolchains, or install it in the selected project environment") }
            args["python"] = python
            if configuration.console != "internalConsole" { args["console"] = "integratedTerminal" }
            return .init(transport: .stdio(.init(executable: URL(fileURLWithPath: adapterPython), arguments: ["-m", "debugpy.adapter"], workingDirectory: workspace, environment: TaskService.environment())), arguments: args)
        case "woody.delve":
            let port = try Self.freePort()
            let process = TaskProcess(), ready = DebugSignal()
            process.onOutput = { [weak self] text in self?.onOutput?(text); if text.contains("DAP server listening") { ready.signal() } }
            lock.withLock { ownedProcesses.append(process) }
            let spec = TaskProcessSpecification(executable: try service.tool("dlv"), arguments: ["dap", "--listen=127.0.0.1:\(port)", "--log-dest=2"], directory: workspace, environment: TaskService.environment())
            Task { [weak self] in do { let result = try await process.run(spec); if result.exitCode != 0, let self, !self.lock.withLock({ self.stopping }) { self.onOutput?("Delve exited: \(result.exitCode)\n") } } catch { self?.reportProcessError(error) } }
            try await ready.wait(timeout: 10)
            args["mode"] = configuration.adapterConfig?["mode"]?.string ?? "exec"
            return .init(transport: .tcp(host: "127.0.0.1", port: port), arguments: args)
        case "woody.esp-gdb":
            guard let program else { throw DebugServiceError.configuration("ESP debug requires the current firmware ELF/symbols artifact") }
            let env = try await service.environmentForIDF()
            let config = configuration.adapterConfig ?? [:]
            guard let board = config["openOcdConfig"]?.string ?? boardConfiguration, !board.isEmpty else { throw DebugServiceError.configuration("Select a matching OpenOCD board/probe configuration") }
            let openOCD = try config["openOcd"]?.string ?? service.toolPaths["openocd"] ?? TaskService.findExecutable("openocd", environment: env)
            guard let openOCD else { throw TaskServiceError.missingTool("Espressif OpenOCD") }
            let target = Self.idfTarget(workspace: workspace)
            let gdbName = target.hasPrefix("esp32c") || target.hasPrefix("esp32h") || target.hasPrefix("esp32p") ? "riscv32-esp-elf-gdb" : "xtensa-\(target)-elf-gdb"
            let gdb = try config["gdb"]?.string ?? service.toolPaths["gdb"] ?? TaskService.findExecutable(gdbName, environment: env) ?? TaskService.findExecutable("xtensa-esp-elf-gdb", environment: env)
            guard let gdb else { throw TaskServiceError.missingTool("Espressif \(gdbName)") }
            let port: UInt16
            if let configuredPort = config["gdbPort"]?.int, (1...65535).contains(configuredPort) { port = UInt16(configuredPort) }
            else { port = try Self.freePort() }
            let ready = DebugSignal(), process = TaskProcess()
            process.onOutput = { [weak self] output in self?.onOutput?(output); if output.contains("Listening on port \(port) for gdb") { ready.signal() } }
            lock.withLock { ownedProcesses.append(process) }
            var openArgs = ["-c", "gdb_port \(port)", "-c", "tcl_port disabled", "-c", "telnet_port disabled"]
            if let scripts = config["openOcdScripts"]?.string ?? env["OPENOCD_SCRIPTS"] { openArgs += ["-s", scripts] }
            openArgs += ["-f", board]
            let spec = TaskProcessSpecification(executable: openOCD, arguments: openArgs, directory: workspace, environment: env)
            Task { [weak self] in do { let result = try await process.run(spec); if result.exitCode != 0, let self, !self.lock.withLock({ self.stopping }) { self.onOutput?("OpenOCD exited: \(result.exitCode)\n") } } catch { self?.reportProcessError(error) } }
            try await ready.wait(timeout: 15)
            let executable = configuration.adapterConfig?["executable"]?.string ?? adapterPath ?? Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("woody-gdb-dap").path
            guard let executable, FileManager.default.isExecutableFile(atPath: executable) else { throw TaskServiceError.missingTool("woody-gdb-dap") }
            args["program"] = program; args["gdb"] = gdb; args["target"] = "127.0.0.1:\(port)"
            args["resetOnConnect"] = config["resetOnConnect"]?.bool ?? true
            return .init(transport: .stdio(.init(executable: URL(fileURLWithPath: executable), workingDirectory: workspace, environment: env)), arguments: args)
        default: throw DebugServiceError.configuration("Debug adapter not registered: \(configuration.type)")
        }
    }

    private func findLLDB(service: TaskService) async throws -> String {
        if let path = try? service.tool("lldb-dap") { return path }
        let process = TaskProcess()
        let found = try await process.run(.init(executable: "/usr/bin/xcrun", arguments: ["--find", "lldb-dap"], directory: service.workspace, environment: TaskService.environment()))
        let path = found.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard found.exitCode == 0, FileManager.default.isExecutableFile(atPath: path) else { throw TaskServiceError.missingTool("lldb-dap (select an Xcode/Swift toolchain)") }
        return path
    }

    private func request(_ command: String, _ arguments: [String: Any] = [:]) async throws -> [String: Any] {
        guard let client = lock.withLock({ self.client }) else { throw DebugServiceError.disconnected }
        return try await client.request(command, arguments: arguments)
    }
    @discardableResult public func setBreakpoints(path: String, lines: [Int], conditions: [Int: String] = [:]) async throws -> [SourceBreakpoint] {
        let points = lines.sorted().map { line -> [String: Any] in var point: [String: Any] = ["line": line]; if let condition = conditions[line] { point["condition"] = condition }; return point }
        let response = try await request("setBreakpoints", ["source": ["path": path], "breakpoints": points, "sourceModified": false])
        let result=(response["breakpoints"] as? [[String: Any]] ?? []).enumerated().map { SourceBreakpoint($0.element, fallbackLine: lines.indices.contains($0.offset) ? lines[$0.offset] : 1) }
        onBreakpointsUpdated?(path,lines,result)
        return result
    }
    public func threads() async throws -> [DebugThread] { let body = try await request("threads"); return (body["threads"] as? [[String: Any]] ?? []).map(DebugThread.init) }
    public func stackTrace(threadID: Int? = nil, start: Int = 0, count: Int = 100) async throws -> [DebugStackFrame] {
        let response = try await request("stackTrace", ["threadId": threadID ?? self.threadID, "startFrame": start, "levels": count])
        return (response["stackFrames"] as? [[String: Any]] ?? []).map(DebugStackFrame.init)
    }
    public func scopes(frameID: Int) async throws -> [DebugScope] { let body = try await request("scopes", ["frameId": frameID]); return (body["scopes"] as? [[String: Any]] ?? []).map(DebugScope.init) }
    public func variables(reference: Int, start: Int = 0, count: Int = 100) async throws -> [DebugVariable] { let body = try await request("variables", ["variablesReference": reference, "start": start, "count": count]); return (body["variables"] as? [[String: Any]] ?? []).map(DebugVariable.init) }
    public func evaluate(_ expression: String, frameID: Int? = nil, context: String = "watch") async throws -> DebugEvaluation {
        var arguments: [String: Any] = ["expression": expression, "context": context]; if let frameID { arguments["frameId"] = frameID }
        let result = try await request("evaluate", arguments)
        return .init(result: result["result"] as? String ?? "", type: result["type"] as? String, variablesReference: result["variablesReference"] as? Int ?? 0)
    }
    public func continueExecution() async throws { _ = try await request("continue", ["threadId": threadID]); setState(.running) }
    public func pause() async throws { _ = try await request("pause", ["threadId": threadID]) }
    public func stepOver() async throws { _ = try await request("next", ["threadId": threadID]); setState(.running) }
    public func stepIn() async throws { _ = try await request("stepIn", ["threadId": threadID]); setState(.running) }
    public func stepOut() async throws { _ = try await request("stepOut", ["threadId": threadID]); setState(.running) }
    public func stop() async {
        lock.withLock { stopping = true; userStopped = true }; setState(.terminating)
        taskService?.cancel()
        if let client = lock.withLock({ self.client }) { _ = try? await client.request("disconnect", arguments: ["restart": false, "terminateDebuggee": currentRequest == "launch"], timeout: 4) }
        await finishSession()
    }
    private func finishSession() async {
        let initializing = lock.withLock { let value = initializationSignal; initializationSignal = nil; return value }
        initializing?.cancel()
        let resources = lock.withLock { () -> (DAPClient?, [TaskProcess], String?, [String]) in
            stopping = true
            let values = (client, ownedProcesses + terminalProcesses, resourceOwner, resourceKeys)
            client = nil; ownedProcesses.removeAll(); terminalProcesses.removeAll(); resourceOwner = nil; resourceKeys = []
            return values
        }
        resources.0?.close(); resources.1.forEach { $0.cancel() }
        for process in resources.1 { await process.stopAndWait() }
        if let owner = resources.2 { await BuildResourcePool.shared.release(resources.3, owner: owner) }
        setState(.inactive)
    }
    public func sendTerminalInput(_ text: String) { lock.withLock { terminalProcesses.last }?.sendInput(text) }
    public func sendTerminalInput(_ data: Data) { lock.withLock { terminalProcesses.last }?.sendInput(data) }
    public func resizeTerminal(rows: UInt16, columns: UInt16) { lock.withLock { terminalProcesses.last }?.resize(rows: rows, columns: columns) }
    private func runInTerminal(_ arguments: [String: Any], workspace: URL) async throws -> [String: Any] {
        guard let args = arguments["args"] as? [String], let executable = args.first else { throw DebugServiceError.configuration("runInTerminal has no executable") }
        var env = TaskService.environment()
        for (key, value) in arguments["env"] as? [String: Any] ?? [:] { if value is NSNull { env.removeValue(forKey: key) } else if let value = value as? String { env[key] = value } }
        let process = TaskProcess()
        process.onOutput = { [weak self] text in guard let self else{return};if let handler=self.onTerminalOutput {handler(text)}else{self.onOutput?(text)} }
        lock.withLock { terminalProcesses.append(process) }
        let spec = TaskProcessSpecification(executable: executable, arguments: Array(args.dropFirst()), directory: URL(fileURLWithPath: arguments["cwd"] as? String ?? workspace.path), environment: env, usePTY: true)
        return try await withCheckedThrowingContinuation { continuation in
            let signal = NSLock(); var finished = false
            process.onStarted = { [weak self] pid in self?.onTerminalStarted?(pid);let first = signal.withLock { if finished { return false }; finished = true; return true }; if first { continuation.resume(returning: ["processId": Int(pid), "shellProcessId": Int(pid)]) } }
            Task { [weak self] in
                do { _ = try await process.run(spec) }
                catch { let first = signal.withLock { if finished { return false }; finished = true; return true }; if first { continuation.resume(throwing: error) } else { self?.reportProcessError(error) } }
            }
        }
    }
    private func reportProcessError(_ error: Error) { if !lock.withLock({ stopping }) { onOutput?(error.localizedDescription + "\n") } }
    static func freePort() throws -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0); guard fd >= 0 else { throw POSIXError(.EIO) }; defer { close(fd) }
        var address = sockaddr_in(); address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); address.sin_family = sa_family_t(AF_INET); address.sin_port = 0; address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let result = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard result == 0 else { throw POSIXError(.EADDRINUSE) }
        var count = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &count) } }
        return UInt16(bigEndian: address.sin_port)
    }
    private static func idfTarget(workspace: URL) -> String {
        let text = (try? String(contentsOf: workspace.appendingPathComponent("sdkconfig"), encoding: .utf8)) ?? ""
        for line in text.split(separator: "\n") where line.hasPrefix("CONFIG_IDF_TARGET=") { return line.dropFirst("CONFIG_IDF_TARGET=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
        return "esp32"
    }
}

public enum ESPDeviceDiscovery {
    public static func serialPorts() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []).filter { $0.hasPrefix("cu.") && !$0.contains("Bluetooth") && !$0.contains("debug-console") }.sorted().map { "/dev/\($0)" }
    }
}

import Foundation

private final class DebugSmokeCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var pieces: [String] = []
    private var code: Int?
    func append(_ value: String) { lock.withLock { pieces.append(value) }; print(value, terminator: "") }
    func exited(_ value: Int?) { lock.withLock { code = value } }
    var output: String { lock.withLock { pieces.joined() } }
    var chunkCount: Int { lock.withLock { pieces.count } }
    var exitCode: Int? { lock.withLock { code } }
}

@main struct LanguageDebugSmoke {
    static func expect(_ condition: Bool, _ reason: String) throws {
        guard condition else { throw DebugServiceError.configuration(reason) }
    }
    static func wait(_ name: String, events: inout AsyncStream<String>.Iterator) async throws {
        while let event = await events.next() {
            if event == name { return }
            if event == "terminated" && name != "terminated" { throw DebugServiceError.adapter("Target terminated before \(name)") }
        }
        throw DebugServiceError.disconnected
    }
    static func main() async {
        DispatchQueue.global().asyncAfter(deadline: .now() + 150) { fputs("FAIL: language debug integration timeout\n", stderr); exit(2) }
        let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath)
        let selection = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "all"
        do {
            if selection == "all" || selection == "python" { try await python(root: root) }
            if selection == "all" || selection == "go" { try await golang(root: root) }
            if selection == "all" || selection == "utf8" { try await unicode(root: root) }
        } catch { fputs("FAIL: \(error.localizedDescription)\n", stderr); exit(1) }
    }

    static func python(root: URL) async throws {
        let workspace = root.appendingPathComponent("Fixtures/python")
        let service = TaskService(workspace: workspace)
        let targetEnvironment = workspace.appendingPathComponent(".venv")
        let targetPython = targetEnvironment.appendingPathComponent("bin/python")
        if !FileManager.default.isExecutableFile(atPath: targetPython.path) {
            let create = TaskProcess()
            let result = try await create.run(.init(executable: try service.tool("python3"), arguments: ["-m", "venv", targetEnvironment.path], directory: workspace, environment: TaskService.environment()))
            try expect(result.exitCode == 0, "Could not create clean project interpreter: \(result.output)")
        }
        try expect(!(await DebugToolInstaller.pythonHasDebugpy(targetPython.path)), "Project interpreter unexpectedly contains debugpy; isolation check needs a clean project venv")
        try expect(await DebugToolInstaller.pythonHasDebugpy(DebugToolInstaller.managedDebugpyPython.path), "Install managed debugpy before running this smoke")
        service.toolPaths["python"] = targetPython.path
        var config = LaunchConfiguration(id: "debug.python", name: "Python real target / managed adapter", type: "woody.debugpy", program: workspace.appendingPathComponent("main.py").path, cwd: workspace.path)
        config.console = "integratedTerminal"
        try await debug(config: config, workspace: workspace, source: workspace.appendingPathComponent("main.py"), service: service, targetInterpreter: targetPython)
        print("PASS: Python debugpy real launch/breakpoint/locals/evaluate/exit; adapter environment is managed and target interpreter is clean project .venv")
    }

    static func golang(root: URL) async throws {
        let workspace = root.appendingPathComponent("Fixtures/go")
        let service = TaskService(workspace: workspace)
        let config = LaunchConfiguration(id: "debug.go", name: "Go real Delve TCP", type: "woody.delve", preLaunchTask: "build.go", program: "${artifact:build.go:executable}", cwd: workspace.path, adapterConfig: ["mode": .string("exec")])
        try await debug(config: config, workspace: workspace, source: workspace.appendingPathComponent("main.go"), service: service, targetInterpreter: nil)
        print("PASS: Go real debug build -> Delve TCP DAP -> breakpoint/locals/evaluate/exit")
    }

    static func debug(config: LaunchConfiguration, workspace: URL, source: URL, service: TaskService, targetInterpreter: URL?) async throws {
        let text = try String(contentsOf: source, encoding: .utf8)
        guard let line = text.components(separatedBy: "\n").firstIndex(where: { $0.contains("WOODY_BREAKPOINT") }).map({ $0 + 1 }) else { throw DebugServiceError.configuration("Fixture breakpoint marker missing") }
        let capture = DebugSmokeCapture()
        service.onOutput = { print($0, terminator: "") }
        let debugger = DebugService(taskService: service)
        debugger.onOutput = capture.append
        let stream = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(32))
        debugger.onEvent = { name, body in
            if name == "exited" { capture.exited(body["exitCode"] as? Int) }
            if name == "stopped" || name == "terminated" { stream.continuation.yield(name) }
        }
        var events = stream.stream.makeAsyncIterator()
        do {
            try await debugger.start(configuration: config, workspace: workspace, breakpoints: [source.path: [line]], currentFile: source)
            try await wait("stopped", events: &events)
            let frames = try await debugger.stackTrace()
            guard let frame = frames.first else { throw DebugServiceError.configuration("No stack frame at breakpoint") }
            try expect(frame.path == source.path, "Breakpoint stopped in wrong source: \(frame.path ?? "nil")")
            let scopes = try await debugger.scopes(frameID: frame.id)
            var locals: [DebugVariable] = []
            for scope in scopes where !scope.expensive { locals += try await debugger.variables(reference: scope.variablesReference) }
            try expect(locals.contains { $0.name == "a" && $0.value.contains("19") }, "Missing real local a=19")
            try expect(locals.contains { $0.name == "b" && $0.value.contains("23") }, "Missing real local b=23")
            let value = try await debugger.evaluate("a + b", frameID: frame.id)
            try expect(value.result.contains("42"), "Expression did not evaluate to 42: \(value.result)")
            if let targetInterpreter {
                let interpreter = try await debugger.evaluate("sys.executable", frameID: frame.id)
                try expect(interpreter.result.contains(targetInterpreter.path), "Target interpreter was replaced by adapter venv: \(interpreter.result)")
                let environment = try await debugger.evaluate("sys.prefix", frameID: frame.id)
                try expect(environment.result.contains(targetInterpreter.deletingLastPathComponent().deletingLastPathComponent().path), "Target prefix was not project venv: \(environment.result)")
            } else {
                try expect(service.lastResult?.executable != nil, "Go prelaunch did not publish current executable")
            }
            try await debugger.continueExecution()
            try await wait("terminated", events: &events)
            await debugger.stop()
            try expect(capture.exitCode == nil || capture.exitCode == 0, "Target exited with \(capture.exitCode ?? -1)")
            try expect(capture.output.contains(targetInterpreter == nil ? "Woody Go fixture: 42" : "Woody Python fixture: 42"), "Target output marker missing")
        } catch { await debugger.stop(); throw error }
    }

    static func unicode(root: URL) async throws {
        let service = TaskService(workspace: root)
        let process = TaskProcess(), capture = DebugSmokeCapture()
        process.onOutput = capture.append
        let result = try await process.run(.init(executable: try service.tool("python3"), arguments: ["-u", root.appendingPathComponent("Fixtures/UTF8Output.py").path], directory: root, environment: TaskService.environment()))
        let expected = "中文🙂é𝄞编辑器\n"
        try expect(result.exitCode == 0, "Unicode writer failed")
        try expect(result.output == expected, "Raw captured output changed Unicode scalars")
        try expect(capture.output == expected, "Incremental callback corrupted UTF-8 across reads")
        try expect(capture.chunkCount > 1 && !capture.output.contains("\u{fffd}"), "Unicode fixture did not exercise incremental output")
        print("PASS: TaskProcess preserved Chinese, emoji and four-byte UTF-8 scalars written one byte per OS write (\(capture.chunkCount) decoded callbacks)")
    }
}

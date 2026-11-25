import Foundation

private final class EmbeddedCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var output = ""
    func stopped() -> Int { lock.withLock { count += 1; return count } }
    var stopCount: Int { lock.withLock { count } }
    func append(_ text: String) { lock.withLock { output += text; if output.utf8.count > 512 * 1024 { output = String(output.suffix(128 * 1024)) } }; print(text, terminator: "") }
    var text: String { lock.withLock { output } }
}

/// Runs the actual ESP32 firmware in Espressif QEMU, through native Go DAP -> vendor GDB/MI.
/// It does not connect to hardware, OpenOCD, a serial port or a JTAG probe.
@main struct EmbeddedDebugSmoke {
    static func expect(_ value: Bool, _ message: String) throws { if !value { throw DebugServiceError.configuration(message) } }
    static func main() async {
        setbuf(stdout, nil)
        DispatchQueue.global().asyncAfter(deadline: .now() + 110) { fputs("FAIL: embedded debug timeout\n", stderr); exit(2) }
        do {
            guard CommandLine.arguments.count >= 3 else { throw DebugServiceError.configuration("Arguments: <built ESP-IDF project> <Go DAP adapter> [IDF SDK]") }
            let project = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
            let bridge = URL(fileURLWithPath: CommandLine.arguments[2])
            let sdk = URL(fileURLWithPath: CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("esp/esp-idf").path)
            let service = TaskService(workspace: project); service.idfRoot = sdk
            let environment = try await service.environmentForIDF()
            let qemu = try locate("qemu-system-xtensa", package: "qemu-xtensa", suffix: "qemu/bin/qemu-system-xtensa", environment: environment)
            let gdb = try locate("xtensa-esp32-elf-gdb", package: "xtensa-esp-elf-gdb", suffix: "xtensa-esp-elf-gdb/bin/xtensa-esp32-elf-gdb", environment: environment)
            guard let python = try TaskService.findExecutable("python", environment: environment) else { throw TaskServiceError.missingTool("ESP-IDF Python") }
            let build = project.appendingPathComponent("build")
            let description = try JSONSerialization.jsonObject(with: Data(contentsOf: build.appendingPathComponent("project_description.json"))) as? [String: Any] ?? [:]
            try expect(description["target"] as? String == "esp32", "This available QEMU fixture requires an ESP32 Xtensa build")
            let elfName = description["app_elf"] as? String ?? "hello_world.elf"
            let elf = elfName.hasPrefix("/") ? URL(fileURLWithPath: elfName) : build.appendingPathComponent(elfName)
            let source = project.appendingPathComponent("main/hello_world_main.c")
            let sourceText = try String(contentsOf: source, encoding: .utf8)
            guard let breakpointLine = sourceText.components(separatedBy: "\n").firstIndex(where: { $0.contains("printf(\"Hello world!") }).map({ $0 + 1 }) else { throw DebugServiceError.configuration("Hello world fixture marker missing") }
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("woody-embedded-debug-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
            let image = temporary.appendingPathComponent("flash.bin"), efuse = temporary.appendingPathComponent("efuse.bin")
            let merge = TaskProcess(); merge.onOutput = { print($0, terminator: "") }
            let flashSize = ((try? String(contentsOf: project.appendingPathComponent("sdkconfig"), encoding: .utf8)) ?? "").components(separatedBy: "\n").first(where: { $0.hasPrefix("CONFIG_ESPTOOLPY_FLASHSIZE=") })?.components(separatedBy: "=").last?.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) ?? "2MB"
            let merged = try await merge.run(.init(executable: python, arguments: ["-m", "esptool", "--chip", "esp32", "merge_bin", "--output", image.path, "--fill-flash-size", flashSize, "@flash_args"], directory: build, environment: environment))
            try expect(merged.exitCode == 0, "Creating a temporary QEMU flash image failed")
            let writeEfuse = TaskProcess()
            let efuseResult = try await writeEfuse.run(.init(executable: python, arguments: ["-B", "-c", "import sys; sys.path.insert(0, sys.argv[1]); from idf_py_actions.qemu_ext import QEMU_TARGETS; open(sys.argv[2], 'wb').write(QEMU_TARGETS['esp32'].default_efuse)", sdk.appendingPathComponent("tools").path, efuse.path], directory: temporary, environment: environment))
            try expect(efuseResult.exitCode == 0, "Could not load the SDK's default QEMU efuse image: \(efuseResult.output)")
            let port = try DebugService.freePort()
            let qemuProcess = TaskProcess(), qemuOutput = EmbeddedCapture()
            qemuProcess.onOutput = qemuOutput.append
            let qemuArguments = ["-M", "esp32", "-m", "4M", "-nographic", "-monitor", "none", "-serial", "stdio", "-nic", "none", "-drive", "file=\(image.path),if=mtd,format=raw", "-drive", "file=\(efuse.path),if=none,format=raw,id=efuse", "-global", "driver=nvram.esp32.efuse,property=drive,value=efuse", "-global", "driver=timer.esp32.timg,property=wdt_disable,value=true", "-gdb", "tcp:127.0.0.1:\(port)", "-S"]
            print("QEMU: \(qemu)\nGDB: \(gdb)\nELF: \(elf.path)\nFlash image: \(image.path)\n")
            let qemuRun = Task { try await qemuProcess.run(.init(executable: qemu, arguments: qemuArguments, directory: temporary, environment: environment)) }
            try await Task.sleep(nanoseconds: 500_000_000)
            try expect(qemuProcess.pid != nil, "QEMU exited before GDB connection: \(qemuOutput.text)")
            let debug = DebugService(taskService: service), capture = EmbeddedCapture()
            let stream = AsyncStream<Int>.makeStream(bufferingPolicy: .bufferingNewest(16))
            debug.onOutput = capture.append
            debug.onEvent = { name, _ in if name == "stopped" { stream.continuation.yield(capture.stopped()) } }
            debug.registerAdapter(id: "woody.fixture.qemu") { _, _, program in
                let arguments: [String: Any] = ["gdb": gdb, "program": program ?? elf.path, "cwd": project.path, "target": "127.0.0.1:\(port)", "resetOnConnect": false, "continueOnAttach": false]
                return DebugAdapterDescriptor(transport: .stdio(.init(executable: bridge, workingDirectory: project, environment: environment)), arguments: arguments)
            }
            do {
                let config = LaunchConfiguration(name: "ESP32 QEMU through native MI adapter", type: "woody.fixture.qemu", request: "attach", program: elf.path)
                try await debug.start(configuration: config, workspace: project, breakpoints: [source.path: [breakpointLine]])
                let initialStops = capture.stopCount
                var events = stream.stream.makeAsyncIterator()
                try await debug.continueExecution()
                while let count = await events.next() { if count > initialStops { break } }
                let frames = try await debug.stackTrace()
                guard let frame = frames.first else { throw DebugServiceError.configuration("No embedded stack frame at breakpoint") }
                print("Stopped: \(frame.name) \(frame.path ?? "?"):\(frame.line)")
                try expect(frame.name.contains("app_main"), "QEMU did not hit app_main: \(frame.name)")
                try expect(frame.path.map({ URL(fileURLWithPath: $0).resolvingSymlinksInPath() }) == source, "Wrong embedded source path")
                let evaluated = try await debug.evaluate("sizeof(int) + 38", frameID: frame.id)
                try expect(evaluated.result == "42", "Vendor GDB expression result was \(evaluated.result)")
                let scopes = try await debug.scopes(frameID: frame.id)
                if let scope = scopes.first { let variables = try await debug.variables(reference: scope.variablesReference); print("Embedded variables: \(variables.map { $0.name }.joined(separator: ", "))") }
                let beforeStep = capture.stopCount
                try await debug.stepOver()
                while let count = await events.next() { if count > beforeStep { break } }
                let after = try await debug.stackTrace()
                try expect(after.first?.name.contains("app_main") == true, "Embedded step left app_main unexpectedly")
                print("Step: \(after.first?.name ?? "?"):\(after.first?.line ?? 0)")
                await debug.stop()
                await qemuProcess.stopAndWait(); _ = try? await qemuRun.value
                print("PASS: real ESP32 Xtensa firmware in Espressif QEMU -> native Go DAP/MI -> vendor GDB: app_main breakpoint, stack, variables, evaluate 42, step and detach. No physical JTAG/flash performed.")
            } catch { await debug.stop(); await qemuProcess.stopAndWait(); _ = try? await qemuRun.value; throw error }
        } catch { fputs("FAIL: \(error.localizedDescription)\n", stderr); exit(1) }
    }
    static func locate(_ command: String, package: String, suffix: String, environment: [String: String]) throws -> String {
        if let found = try TaskService.findExecutable(command, environment: environment) { return found }
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".espressif/tools/\(package)")
        for version in ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
            let path = version.appendingPathComponent(suffix).path
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        throw TaskServiceError.missingTool(command)
    }
}

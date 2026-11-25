// Builds copied upstream examples through Woody's actual ESP-IDF provider.
// No flash/erase/monitor/device commands are issued and no SDK files are changed.
import Foundation

@main
struct WoodyESPBuildSmoke {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let sdk = URL(fileURLWithPath: arguments.first ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("esp/esp-idf").path)
        let targets = arguments.count > 1 ? Array(arguments.dropFirst()) : ["esp32", "esp32c3"]
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("woody-esp-build-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            var records = [[String: Any]]()
            for target in targets {
                let project = scratch.appendingPathComponent(target)
                let source = sdk.appendingPathComponent("examples/get-started/hello_world")
                try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
                for name in ["CMakeLists.txt", "main"] { try FileManager.default.copyItem(at: source.appendingPathComponent(name), to: project.appendingPathComponent(name)) }
                let output = try ESPBuildLog(project.appendingPathComponent("woody-build.log"))
                let service = TaskService(workspace: project)
                service.idfRoot = sdk
                service.onOutput = { output.append($0) }
                service.onState = { state in print("[\(target)] \(state.displayName)") }
                var record: [String: Any] = ["target": target, "sdk": sdk.path, "project": project.path, "log": output.url.path,
                                              "flashAttempted": false, "hardwareVerified": false]
                let started = Date()
                do {
                    let environment = try await service.environmentForIDF()
                    let compilerName = target == "esp32" ? "xtensa-esp32-elf-gcc" : "riscv32-esp-elf-gcc"
                    record["compiler"] = try TaskService.findExecutable(compilerName, environment: environment) ?? NSNull()
                    record["idfPython"] = try TaskService.findExecutable("python", environment: environment) ?? NSNull()
                    var configure = WorkspaceTask(id: "\(target).configure", label: "ESP-IDF \(target) reconfigure",
                                                  provider: ProviderTask(providerId: "woody.esp-idf", action: "reconfigure", options: ["buildDirectory": .string("build")]))
                    configure.env = ["IDF_TARGET": target, "CMAKE_BUILD_PARALLEL_LEVEL": "4"]
                    var build = WorkspaceTask(id: "\(target).build", label: "ESP-IDF \(target) build",
                                              provider: ProviderTask(providerId: "woody.esp-idf", action: "build", options: ["buildDirectory": .string("build")]), dependsOn: [configure.id])
                    build.env = configure.env
                    let result = try await service.run(task: build, dependencies: [configure])
                    let artifactData = try JSONEncoder().encode(result.artifacts)
                    let artifactJSON = try JSONSerialization.jsonObject(with: artifactData)
                    record["buildRunId"] = result.runID
                    record["artifacts"] = artifactJSON
                    let executable = result.artifacts.first { $0.taskId == build.id && $0.role == "symbols" }?.url
                    if let executable {
                        let elf = try Data(contentsOf: executable, options: .mappedIfSafe)
                        let machine = elf.count >= 20 ? Int(elf[18]) | (Int(elf[19]) << 8) : -1
                        record["elfMachine"] = machine
                        record["elfBytes"] = elf.count
                        record["elf"] = executable.path
                        record["elfValid"] = elf.prefix(4) == Data([0x7f, 0x45, 0x4c, 0x46]) && machine == (target == "esp32" ? 94 : 243)
                    } else { record["elfValid"] = false }
                    let database = project.appendingPathComponent("build/compile_commands.json")
                    let commands = (try? JSONSerialization.jsonObject(with: Data(contentsOf: database))) as? [Any] ?? []
                    record["compileCommands"] = database.path
                    record["compileCommandCount"] = commands.count
                    record["passed"] = record["elfValid"] as? Bool == true && !commands.isEmpty && result.exitCode == 0
                    record["state"] = "built"
                } catch {
                    record["passed"] = false
                    record["state"] = "blocked-or-failed"
                    record["error"] = error.localizedDescription
                    record["outputTail"] = output.tail
                }
                record["elapsedSeconds"] = Date().timeIntervalSince(started)
                records.append(record)
                let data = try JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys])
                try data.write(to: project.appendingPathComponent("woody-result.json"), options: .atomic)
                print(String(decoding: data, as: UTF8.self))
            }
            let result: [String: Any] = ["sdk": sdk.path, "scratch": scratch.path, "results": records, "hardwareVerified": false]
            let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: scratch.appendingPathComponent("summary.json"), options: .atomic)
            print("ESP build evidence: \(scratch.path)")
            if records.contains(where: { $0["passed"] as? Bool != true }) { exit(1) }
        } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
    }
}

private final class ESPBuildLog: @unchecked Sendable {
    let url: URL
    private let handle: FileHandle
    private let lock = NSLock()
    private var value = ""
    init(_ url: URL) throws {
        self.url = url
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
    }
    func append(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        handle.write(Data(text.utf8))
        value += text
        if value.utf8.count > 16 * 1024 { value = String(value.suffix(8192)) }
    }
    var tail: String { lock.lock(); defer { lock.unlock() }; return value }
    deinit { try? handle.close() }
}

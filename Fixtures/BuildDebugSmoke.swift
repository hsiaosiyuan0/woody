import Foundation

/// Real CMake -> current BuildArtifact -> LLDB-DAP integration, not a mock adapter.
@main struct BuildDebugSmoke {
    static func main() async {
        do {
            let workspace = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath + "/Fixtures/native")
            let service = TaskService(workspace: workspace)
            service.onOutput = { print($0, terminator: "") }
            let debug = DebugService(taskService: service)
            debug.onOutput = { print($0, terminator: "") }
            let stream = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(16))
            debug.onEvent = { event, _ in stream.continuation.yield(event) }
            var events = stream.stream.makeAsyncIterator()
            DispatchQueue.global().asyncAfter(deadline: .now() + 45) { fputs("FAIL: integration timeout\n", stderr); exit(2) }
            let configurations = try LaunchConfiguration.load(workspace: workspace)
            guard let configuration = configurations.first else { throw DebugServiceError.configuration("Fixture launch configuration is missing") }
            let source = workspace.appendingPathComponent(CommandLine.arguments.dropFirst(2).first ?? "main.c").path
            try await debug.start(configuration: configuration, workspace: workspace, breakpoints: [source: [4]])
            while await events.next() != "stopped" {}
            guard let result = service.lastResult, let executable = result.executable, FileManager.default.isExecutableFile(atPath: executable.path) else { throw DebugServiceError.configuration("Current build did not publish a real executable") }
            let frames = try await debug.stackTrace()
            guard let frame = frames.first, frame.path == source else { throw DebugServiceError.configuration("Breakpoint did not stop in fixture source") }
            let scopes = try await debug.scopes(frameID: frame.id)
            var values: [DebugVariable] = []
            for scope in scopes where !scope.expensive { values += try await debug.variables(reference: scope.variablesReference) }
            guard values.contains(where: { $0.name == "a" && $0.value.contains("19") }), values.contains(where: { $0.name == "b" && $0.value.contains("23") }) else { throw DebugServiceError.configuration("LLDB locals did not contain fixture arguments") }
            let evaluation = try await debug.evaluate("a + b", frameID: frame.id)
            guard evaluation.result.contains("42") else { throw DebugServiceError.configuration("Expression evaluation failed: \(evaluation.result)") }
            try await debug.stepOver()
            while await events.next() != "stopped" {}
            let afterStep = try await debug.stackTrace()
            guard afterStep.first?.line == 5 else { throw DebugServiceError.configuration("Step did not reach next fixture line") }
            try await debug.continueExecution()
            while await events.next() != "terminated" {}
            await debug.stop()
            let pty = TaskProcess()
            let terminal = try await pty.run(.init(executable: "/bin/sh", arguments: ["-c", "test -t 0 && test -t 1 && printf 'pty-ok\\n'"], directory: workspace, environment: TaskService.environment(), usePTY: true))
            guard terminal.exitCode == 0, terminal.output.contains("pty-ok") else { throw DebugServiceError.configuration("PTY descriptors are not terminals") }
            let cancelled = TaskProcess()
            let clock = Date()
            let running = Task { try await cancelled.run(.init(executable: "/bin/sh", arguments: ["-c", "sleep 20 & wait"], directory: workspace, environment: TaskService.environment())) }
            try await Task.sleep(nanoseconds: 150_000_000)
            cancelled.cancel()
            do { _ = try await running.value; throw DebugServiceError.configuration("Cancelled task completed as success") }
            catch TaskServiceError.cancelled {}
            guard Date().timeIntervalSince(clock) < 4 else { throw DebugServiceError.configuration("Process tree cancellation was too slow") }
            print("PASS: real \(workspace.lastPathComponent) build artifact, LLDB breakpoint/locals/evaluate/step/continue, PTY and process-group cancellation")
        } catch {
            fputs("FAIL: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}

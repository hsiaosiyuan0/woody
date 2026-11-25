import Foundation
import Darwin

private final class TerminalCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""
    func append(_ text: String) { lock.lock(); value += text; lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return value }
    func waitFor(_ text: String, timeout: Double = 5) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if self.text.contains(text) { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw NSError(domain: "Woody.TerminalSmoke", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing \(text); output: \(self.text)"])
    }
}

@main struct InteractiveTerminalSmoke {
    static func main() async {
        let process = TaskProcess(), capture = TerminalCapture()
        process.onOutput = capture.append
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("woody-interactive-terminal-\(UUID().uuidString)")
        var environment = ProcessInfo.processInfo.environment
        environment["ZDOTDIR"] = directory.path
        environment["PROMPT"] = "woody> "
        environment["HISTFILE"] = "/dev/null"
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let run = Task { try await process.run(.init(executable: "/bin/zsh", arguments: ["-l"], directory: directory, environment: environment, usePTY: true)) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 25) { fputs("FAIL: terminal smoke timeout\n", stderr); exit(2) }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let deadline = Date().addingTimeInterval(5)
            while process.pid == nil && Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
            guard process.pid != nil else { throw NSError(domain: "Woody.TerminalSmoke", code: 2) }
            process.sendInput("printf '\\x52\\x45\\x41\\x44\\x59\\n'\r")
            try await capture.waitFor("READY\r\n")
            guard !capture.text.contains("can't set tty pgrp"), !capture.text.contains("no job control") else { throw NSError(domain: "Woody.TerminalSmoke", code: 3) }
            process.resize(rows: 41, columns: 117)
            process.sendInput("stty size; printf '\\x50\\x54\\x59_UTF8:中文🙂\\n'\r")
            try await capture.waitFor("41 117")
            try await capture.waitFor("PTY_UTF8:中文🙂")
            let beforeInterrupt = Date()
            process.sendInput("printf '\\x53\\x4c\\x45\\x45\\x50_READY\\n'; sleep 20\r")
            try await capture.waitFor("SLEEP_READY\r\n")
            try await Task.sleep(nanoseconds: 250_000_000)
            process.sendInput(Data([3]))
            try await Task.sleep(nanoseconds: 150_000_000)
            process.sendInput("printf '\\x41\\x46\\x54\\x45\\x52_CTRL_C\\n'\r")
            try await capture.waitFor("AFTER_CTRL_C\r\n", timeout: 3)
            guard Date().timeIntervalSince(beforeInterrupt) < 3.5 else { throw NSError(domain: "Woody.TerminalSmoke", code: 4) }
            process.sendInput("printf '\\x45\\x58\\x49\\x54_OK\\n'; exit 0\r")
            let result = try await run.value
            guard result.exitCode == 0, process.pid == nil, result.output.contains("EXIT_OK") else { throw NSError(domain: "Woody.TerminalSmoke", code: 5) }
            let owned = TaskProcess(), jobs = TerminalCapture(); owned.onOutput = jobs.append
            let ownedRun = Task { try await owned.run(.init(executable: "/bin/zsh", arguments: ["-l"], directory: directory, environment: environment, usePTY: true)) }
            do {
                let start = Date().addingTimeInterval(5)
                while owned.pid == nil && Date() < start { try await Task.sleep(nanoseconds: 10_000_000) }
                owned.sendInput("sleep 20 & printf '\\x42\\x47_PID:%d\\n' $!\r")
                try await jobs.waitFor("BG_PID:")
                let expression = try NSRegularExpression(pattern: "BG_PID:([0-9]+)")
                let text = jobs.text as NSString
                guard let match = expression.firstMatch(in: text as String, range: NSRange(location: 0, length: text.length)), let background = Int32(text.substring(with: match.range(at: 1))) else { throw NSError(domain: "Woody.TerminalSmoke", code: 6) }
                await owned.stopAndWait(); _ = try? await ownedRun.value
                let cleanup = Date().addingTimeInterval(2)
                while kill(background, 0) == 0 && Date() < cleanup { try await Task.sleep(nanoseconds: 25_000_000) }
                guard owned.pid == nil, kill(background, 0) == -1, errno == ESRCH else { throw NSError(domain: "Woody.TerminalSmoke", code: 7, userInfo: [NSLocalizedDescriptionKey: "Shell cancellation left its background job alive"]) }
            } catch { await owned.stopAndWait(); _ = try? await ownedRun.value; throw error }
            print("PASS: real login zsh PTY, interactive UTF-8 stdin/output, stty resize 41x117, Ctrl-C interrupted foreground sleep and shell continued, clean exit, cancellation removed owned background job")
        } catch {
            await process.stopAndWait(); _ = try? await run.value
            fputs("FAIL: \(error.localizedDescription)\n", stderr); exit(1)
        }
    }
}

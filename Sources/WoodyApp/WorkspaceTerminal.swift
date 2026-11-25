import Foundation
import WoodyCore

/// Owns a real interactive shell and separate streams for tasks, debug and serial.
/// Terminal history is never built from whichever output tab happens to be selected.
@MainActor final class WebTerminalStore {
    var onData: ((String, String) -> Void)?
    var onChange: (() -> Void)?
    var onExternalInput: ((String, Data) -> Void)?
    var onExternalResize: ((String, Int, Int) -> Void)?

    private struct Session {
        var id: String
        var title: String
        var state = "idle"
        var directory = ""
        var pid: Int32?
        var exitCode: Int32?
        var columns = 100
        var rows = 28
        var history = ""
        var pending = ""
        var input = Data()
        var truncated = false
    }
    private var sessions: [String: Session] = ["shell": Session(id: "shell", title: "zsh")]
    private var shell: TaskProcess?
    private var shellRun: Task<Void, Never>?
    private var shellGeneration = UUID()
    private var flushTask: Task<Void, Never>?
    private(set) var selectedSession = "shell"
    private let maximumHistoryBytes = 1024 * 1024
    private let maximumPendingBytes = 256 * 1024

    var snapshot: [String: Any] {
        let order = ["shell", "task", "run", "debug", "serial"]
        return ["selectedSession": selectedSession, "sessions": order.compactMap { id -> [String: Any]? in
            guard let value = sessions[id] else { return nil }
            return ["id": value.id, "title": value.title, "state": value.state, "cwd": value.directory,
                    "pid": value.pid as Any? ?? NSNull(), "exitCode": value.exitCode as Any? ?? NSNull(),
                    "columns": value.columns, "rows": value.rows]
        }]
    }

    func ensureShell(directory: URL) {
        guard shell == nil else { return }
        let process = TaskProcess(), generation = UUID()
        shellGeneration = generation; shell = process
        var session = sessions["shell"] ?? Session(id: "shell", title: "zsh")
        session.state = "starting"; session.directory = directory.path; session.exitCode = nil
        sessions["shell"] = session
        process.onStarted = { [weak self, weak process] pid in Task { @MainActor in
            guard let self, let process, self.shellGeneration == generation else { return }
            self.sessions["shell"]?.pid = pid; self.sessions["shell"]?.state = "running"
            let size = self.sessions["shell"]!
            process.resize(rows: UInt16(clamping: size.rows), columns: UInt16(clamping: size.columns))
            let input = size.input; self.sessions["shell"]?.input.removeAll()
            process.sendInput(input)
            self.onChange?()
        } }
        process.onOutput = { [weak self] text in Task { @MainActor in
            guard let self, self.shellGeneration == generation else { return }
            self.feed(text, session: "shell")
        } }
        var environment = LanguageServerLocator.toolEnvironment
        environment["TERM_PROGRAM"] = "Woody"
        environment["TERM_PROGRAM_VERSION"] = "0.1.0"
        environment["PWD"] = directory.path
        if environment["LANG"] == nil { environment["LANG"] = "en_US.UTF-8" }
        onChange?()
        shellRun = Task { [weak self] in
            var code: Int32 = 0
            do {
                code = try await process.run(.init(executable: "/bin/zsh", arguments: ["-l"], directory: directory, environment: environment, usePTY: true)).exitCode
            } catch is CancellationError { code = 130 }
            catch TaskServiceError.cancelled { code = 130 }
            catch {
                if self?.shellGeneration == generation { self?.feed("\r\n\(error.localizedDescription)\r\n", session: "shell") }
                code = 1
            }
            guard let self, self.shellGeneration == generation else { return }
            self.flush(); self.shell = nil; self.shellRun = nil
            self.sessions["shell"]?.state = "exited"; self.sessions["shell"]?.pid = nil; self.sessions["shell"]?.exitCode = code
            self.feed("\r\n[Shell exited \(code). Use Restart to open a new shell.]\r\n", session: "shell")
            self.onChange?()
        }
    }

    func beginExternal(_ id: String, title: String, directory: URL, pid: Int32? = nil) {
        guard id != "shell" else { return }
        var session = sessions[id] ?? Session(id: id, title: title)
        session.title = title; session.directory = directory.path; session.pid = pid
        session.state = "running"; session.exitCode = nil
        sessions[id] = session
        if id == "serial" { onChange?() } else { select(id) }
    }
    func finishExternal(_ id: String, exitCode: Int32? = nil) {
        guard sessions[id] != nil else { return }
        sessions[id]?.state = "exited"; sessions[id]?.pid = nil; sessions[id]?.exitCode = exitCode
        flush(); onChange?()
    }
    func select(_ id: String) {
        guard id != "serial", sessions[id] != nil, selectedSession != id else { onChange?(); return }
        selectedSession = id; onChange?()
    }
    func feed(_ text: String, session id: String = "shell") {
        guard !text.isEmpty else { return }
        if sessions[id] == nil { sessions[id] = Session(id: id, title: ["task": "Task", "run": "Run", "debug": "Debug target", "serial": "Serial monitor"][id] ?? id) }
        sessions[id]!.history += text; sessions[id]!.pending += text
        if sessions[id]!.history.utf8.count > maximumHistoryBytes { sessions[id]!.history = String(sessions[id]!.history.suffix(maximumHistoryBytes / 2)) }
        if sessions[id]!.pending.utf8.count > maximumPendingBytes {
            sessions[id]!.pending = String(sessions[id]!.pending.suffix(maximumPendingBytes / 2)); sessions[id]!.truncated = true
        }
        if flushTask == nil { flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 16_000_000)
            guard !Task.isCancelled else { return }; self?.flush()
        } }
    }
    func input(_ text: String, session id: String = "shell") { input(Data(text.utf8), session: id) }
    func input(_ data: Data, session id: String = "shell") {
        guard !data.isEmpty else { return }
        if id == "shell" {
            if let shell, shell.pid != nil { shell.sendInput(data) }
            else if sessions[id]?.state == "starting", (sessions[id]?.input.count ?? 0) + data.count <= 64 * 1024 { sessions[id]?.input.append(data) }
        } else if sessions[id]?.state == "running" { onExternalInput?(id, data) }
    }
    func resize(columns: Int, rows: Int, session id: String = "shell") {
        guard sessions[id] != nil else { return }
        let columns = max(10, min(1000, columns)), rows = max(2, min(500, rows))
        sessions[id]?.columns = columns; sessions[id]?.rows = rows
        if id == "shell" { shell?.resize(rows: UInt16(rows), columns: UInt16(columns)) }
        else { onExternalResize?(id, columns, rows) }
    }
    func clear(session id: String = "shell") {
        guard sessions[id] != nil else { return }
        sessions[id]?.history = ""; sessions[id]?.pending = ""; sessions[id]?.truncated = false
        onData?(id, "\u{1b}c")
        if id == "shell", shell != nil { shell?.sendInput("\u{c}") }
    }
    func replay() {
        flush()
        for (id, value) in sessions where !value.history.isEmpty { onData?(id, "\u{1b}c" + value.history) }
        onChange?()
    }
    func restartShell(directory: URL) async {
        await stopShell(); clear(session: "shell"); ensureShell(directory: directory)
    }
    func shutdown() async {
        flushTask?.cancel(); flushTask = nil
        await stopShell()
        for id in Array(sessions.keys) where id != "shell" { sessions[id]?.state = "exited"; sessions[id]?.pid = nil }
        onChange?()
    }
    func resetWorkspace() async {
        await shutdown()
        for id in Array(sessions.keys) { onData?(id, "\u{1b}c") }
        sessions = ["shell": Session(id: "shell", title: "zsh")]; selectedSession = "shell"; onChange?()
    }
    private func stopShell() async {
        let old = shell; let running = shellRun
        shellGeneration = UUID(); shell = nil; shellRun = nil
        if let old { await old.stopAndWait() }; await running?.value
        sessions["shell"]?.state = "exited"; sessions["shell"]?.pid = nil
    }
    private func flush() {
        flushTask?.cancel(); flushTask = nil
        for id in Array(sessions.keys) {
            guard let value = sessions[id], !value.pending.isEmpty else { continue }
            sessions[id]?.pending = ""; sessions[id]?.truncated = false
            onData?(id, (value.truncated ? "\r\n[Earlier pending terminal output was discarded.]\r\n" : "") + value.pending)
        }
    }
}

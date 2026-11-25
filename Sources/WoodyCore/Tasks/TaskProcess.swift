import Foundation
import Darwin

/// A process group with byte-stream output and an optional real pseudo-terminal.
/// No shell is inserted. Cancellation stops the entire group before resources are released.
public final class TaskProcess: @unchecked Sendable {
    public var onOutput: ((String) -> Void)?
    public var onStarted: ((Int32) -> Void)?
    private let lock = NSLock()
    private var processID: Int32 = 0
    private var inputFD: Int32 = -1
    private var cancelled = false
    public var pid: Int32? { lock.lock(); defer { lock.unlock() }; return processID > 0 ? processID : nil }
    public init() {}

    public func run(_ specification: TaskProcessSpecification) async throws -> (exitCode: Int32, output: String) {
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do { continuation.resume(returning: try self.runBlocking(specification)) }
                    catch { continuation.resume(throwing: error) }
                }
            }
        }, onCancel: { self.cancel() })
    }

    private func runBlocking(_ spec: TaskProcessSpecification) throws -> (Int32, String) {
        lock.lock(); let wasCancelled = cancelled; lock.unlock()
        if wasCancelled { throw TaskServiceError.cancelled }
        var outputPipe: [Int32] = [-1, -1]
        var inputPipe: [Int32] = [-1, -1]
        var master: Int32 = -1, slave: Int32 = -1
        if spec.usePTY {
            var size = winsize(ws_row: 32, ws_col: 120, ws_xpixel: 0, ws_ypixel: 0)
            guard openpty(&master, &slave, nil, nil, &size) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        } else {
            guard pipe(&outputPipe) == 0, pipe(&inputPipe) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        }
        let childIn = spec.usePTY ? slave : inputPipe[0]
        let childOut = spec.usePTY ? slave : outputPipe[1]
        let parentIn = spec.usePTY ? master : inputPipe[1]
        let parentOut = spec.usePTY ? master : outputPipe[0]
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions); posix_spawnattr_init(&attributes)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        posix_spawn_file_actions_adddup2(&actions, childIn, STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, childOut, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, childOut, STDERR_FILENO)
        posix_spawn_file_actions_addclose(&actions, parentIn)
        if parentOut != parentIn { posix_spawn_file_actions_addclose(&actions, parentOut) }
        if childIn > STDERR_FILENO { posix_spawn_file_actions_addclose(&actions, childIn) }
        if childOut != childIn, childOut > STDERR_FILENO { posix_spawn_file_actions_addclose(&actions, childOut) }
        posix_spawn_file_actions_addchdir_np(&actions, spec.directory.path)
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
        var environment = spec.environment
        if spec.usePTY { environment["TERM"] = "xterm-256color"; environment["COLORTERM"] = "truecolor" }
        let argv = ([spec.executable] + spec.arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        var child: pid_t = 0
        let result = argv.withUnsafeBufferPointer { argp in
            envp.withUnsafeBufferPointer { ep in
                posix_spawn(&child, spec.executable, &actions, &attributes, UnsafeMutablePointer(mutating: argp.baseAddress!), UnsafeMutablePointer(mutating: ep.baseAddress!))
            }
        }
        close(childIn); if childOut != childIn { close(childOut) }
        guard result == 0 else {
            close(parentIn); if parentOut != parentIn { close(parentOut) }
            throw POSIXError(.init(rawValue: result) ?? .EIO)
        }
        lock.lock(); processID = child; inputFD = parentIn; let cancelNow = cancelled; lock.unlock()
        onStarted?(child)
        if cancelNow { kill(-child, SIGINT) }
        var output = Data(), tail = Data(), buffer = [UInt8](repeating: 0, count: 16_384)
        let exited = DispatchGroup(), statusBox = ProcessWaitStatus()
        let spawnedPID = child
        exited.enter()
        DispatchQueue.global(qos: .utility).async {
            var status: Int32 = 0
            while waitpid(spawnedPID, &status, 0) < 0 && errno == EINTR {}
            statusBox.status = status
            kill(-spawnedPID, SIGTERM)
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { kill(-spawnedPID, SIGKILL) }
            exited.leave()
        }
        while true {
            let count = Darwin.read(parentOut, &buffer, buffer.count)
            if count <= 0 { if count < 0 && errno == EINTR { continue }; break }
            let chunk = Data(buffer[0..<count])
            output.append(chunk)
            if output.count > 2 * 1024 * 1024 { output.removeFirst(output.count - 2 * 1024 * 1024) }
            tail.append(chunk)
            var end = tail.count
            // Retain an incomplete UTF-8 suffix until the next read.
            while end > max(0, tail.count - 4), String(data: tail.prefix(end), encoding: .utf8) == nil { end -= 1 }
            if end > 0 {
                self.onOutput?(String(decoding: tail.prefix(end), as: UTF8.self)); tail.removeFirst(end)
            }
            if tail.count > 8 { self.onOutput?(String(decoding: tail, as: UTF8.self)); tail.removeAll(keepingCapacity: true) }
        }
        if !tail.isEmpty { self.onOutput?(String(decoding: tail, as: UTF8.self)) }
        exited.wait()
        let status = statusBox.status
        lock.lock(); processID = 0; inputFD = -1; let endedCancelled = cancelled; lock.unlock()
        close(parentIn)
        if parentOut != parentIn { close(parentOut) }
        if endedCancelled { throw TaskServiceError.cancelled }
        let signal = status & 0x7f
        let exitCode: Int32 = signal == 0 ? ((status >> 8) & 0xff) : (128 + signal)
        return (exitCode, String(decoding: output, as: UTF8.self))
    }

    public func sendInput(_ text: String) {
        lock.lock(); let fd = inputFD; lock.unlock()
        guard fd >= 0, let data = text.data(using: .utf8) else { return }
        data.withUnsafeBytes { bytes in _ = Darwin.write(fd, bytes.baseAddress!, bytes.count) }
    }
    public func resize(rows: UInt16, columns: UInt16) {
        lock.lock(); let fd = inputFD; let child = processID; lock.unlock()
        guard fd >= 0 else { return }
        var size = winsize(ws_row: rows, ws_col: columns, ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(fd, TIOCSWINSZ, &size)
        if child > 0 { kill(-child, SIGWINCH) }
    }
    public func cancel() {
        lock.lock(); cancelled = true; let child = processID; lock.unlock()
        guard child > 0 else { return }
        kill(-child, SIGINT)
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { [weak self] in
            guard self?.pid == child else { return }; kill(-child, SIGTERM)
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [weak self] in
                if self?.pid == child { kill(-child, SIGKILL) }
            }
        }
    }
    public func stopAndWait() async {
        cancel()
        let deadline = Date().addingTimeInterval(5)
        while pid != nil && Date() < deadline { try? await Task.sleep(nanoseconds: 25_000_000) }
        if let child = pid {
            kill(-child, SIGKILL)
            let finalDeadline = Date().addingTimeInterval(1)
            while pid != nil && Date() < finalDeadline { try? await Task.sleep(nanoseconds: 25_000_000) }
        }
    }
}

private final class ProcessWaitStatus: @unchecked Sendable { var status: Int32 = 0 }

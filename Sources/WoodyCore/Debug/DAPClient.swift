import Foundation
import Network

/// DAP has seq/request_seq and is deliberately separate from JSON-RPC.
public final class DAPClient: @unchecked Sendable {
    public var onEvent: ((String, [String: Any]) -> Void)?
    public var onOutput: ((String) -> Void)?
    public var onClosed: ((Error?) -> Void)?
    public var onRequest: ((String, [String: Any]) async throws -> [String: Any])?
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "woody.dap.tcp", qos: .userInitiated)
    private var process: FramedProcessConnection?
    private var tcp: NWConnection?
    private var framer = ContentLengthFramer()
    private var sequence = 0
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var closed = false

    public init() {}
    public func connect(_ transport: DebugAdapterTransport) async throws {
        lock.withLock { closed = false }
        switch transport {
        case .stdio(let configuration):
            let child = FramedProcessConnection(configuration: configuration)
            child.onMessage = { [weak self] in self?.receive($0) }
            child.onStderr = { [weak self] in self?.onOutput?($0) }
            child.onError = { [weak self] in self?.fail($0) }
            child.onExit = { [weak self] code in self?.fail(code == 0 ? nil : DebugServiceError.adapter("Debug adapter exited: \(code)")) }
            lock.withLock { process = child }
            try child.start()
        case .tcp(let host, let port):
            let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            lock.withLock { tcp = connection }
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let gate = DAPOnce()
                connection.stateUpdateHandler = { [weak self] state in
                    switch state {
                    case .ready:
                        if gate.claim() { continuation.resume(); self?.readTCP() }
                    case .failed(let error):
                        if gate.claim() { continuation.resume(throwing: error) }
                        self?.fail(error)
                    case .cancelled:
                        if gate.claim() { continuation.resume(throwing: DebugServiceError.disconnected) }
                    default: break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 10) {
                    if gate.claim() { continuation.resume(throwing: DebugServiceError.timeout("TCP connect")); connection.cancel() }
                }
            }
        }
    }

    private func readTCP() {
        let connection = lock.withLock { tcp }
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
            guard let self else { return }
            do {
                if let data { for message in try self.framer.append(data) { self.receive(message) } }
                if let error { self.fail(error) }
                else if complete { self.fail(nil) }
                else { self.readTCP() }
            } catch { self.fail(error) }
        }
    }

    public func request(_ command: String, arguments: [String: Any] = [:], timeout: Double = 20) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { continuation in
            let id = lock.withLock { () -> Int in sequence += 1; pending[sequence] = continuation; return sequence }
            do { try send(["seq": id, "type": "request", "command": command, "arguments": arguments]) }
            catch { lock.withLock { pending.removeValue(forKey: id) }?.resume(throwing: error); return }
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                self?.lock.withLock { self?.pending.removeValue(forKey: id) }?.resume(throwing: DebugServiceError.timeout(command))
            }
        }
    }

    private func send(_ object: [String: Any]) throws {
        let (process, tcp, isClosed) = lock.withLock { (self.process, self.tcp, closed) }
        guard !isClosed else { throw DebugServiceError.disconnected }
        if let process { try process.send(object) }
        else if let tcp {
            let data = try ContentLengthFramer.encode(object)
            tcp.send(content: data, completion: .contentProcessed { [weak self] error in if let error { self?.fail(error) } })
        } else { throw DebugServiceError.disconnected }
    }

    private func receive(_ message: [String: Any]) {
        switch message["type"] as? String {
        case "response":
            guard let id = message["request_seq"] as? Int, let continuation = lock.withLock({ pending.removeValue(forKey: id) }) else { return }
            if message["success"] as? Bool == false {
                let body = message["body"] as? [String: Any]
                let text = ((body?["error"] as? [String: Any])?["format"] as? String) ?? message["message"] as? String ?? "Debug request failed"
                continuation.resume(throwing: DebugServiceError.adapter(text))
            } else { continuation.resume(returning: message["body"] as? [String: Any] ?? [:]) }
        case "event":
            guard let name = message["event"] as? String else { return }
            let body = message["body"] as? [String: Any] ?? [:]
            if name == "output", body["category"] as? String != "telemetry", let output = body["output"] as? String { onOutput?(output) }
            onEvent?(name, body)
        case "request":
            guard let command = message["command"] as? String, let requestID = message["seq"] as? Int else { return }
            let arguments = message["arguments"] as? [String: Any] ?? [:]
            Task {
                var response: [String: Any] = ["type": "response", "request_seq": requestID, "command": command]
                do {
                    guard let handler = self.onRequest else { throw DebugServiceError.configuration("Unsupported adapter request \(command)") }
                    response["body"] = try await handler(command, arguments); response["success"] = true
                } catch { response["success"] = false; response["message"] = error.localizedDescription }
                response["seq"] = self.lock.withLock { self.sequence += 1; return self.sequence }
                try? self.send(response)
            }
        default: break
        }
    }

    private func fail(_ error: Error?) {
        let continuations: [CheckedContinuation<[String: Any], Error>]? = lock.withLock {
            if closed { return nil }; closed = true
            let values = Array(pending.values); pending.removeAll(); return values
        }
        guard let continuations else { return }
        for value in continuations { value.resume(throwing: error ?? DebugServiceError.disconnected) }
        onClosed?(error)
    }
    public func close() {
        let (process, tcp) = lock.withLock { (self.process, self.tcp) }
        process?.stop(); tcp?.cancel(); fail(nil)
    }
    deinit { close() }
}

private final class DAPOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false
    func claim() -> Bool { lock.withLock { if claimed { return false }; claimed = true; return true } }
}

final class DebugSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var signalled = false
    private var failure: Error?
    private var waiters: [UUID: CheckedContinuation<Void, Error>] = [:]
    func signal() {
        let values = lock.withLock { signalled = true; let values = Array(waiters.values); waiters.removeAll(); return values }
        for waiter in values { waiter.resume() }
    }
    func wait(timeout: Double = 20) async throws {
        try await withCheckedThrowingContinuation { continuation in
            let id = UUID()
            let status = lock.withLock { () -> (Int, Error?) in if let failure { return (-1, failure) }; if signalled { return (1, nil) }; waiters[id] = continuation; return (0, nil) }
            if let error = status.1 { continuation.resume(throwing: error); return }
            if status.0 == 1 { continuation.resume(); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in self?.lock.withLock { self?.waiters.removeValue(forKey: id) }?.resume(throwing: DebugServiceError.timeout("initialized")) }
        }
    }
    func cancel() {
        reject(CancellationError())
    }
    func reject(_ error: Error) {
        let values = lock.withLock { failure = error; let values = Array(waiters.values); waiters.removeAll(); return values }
        for waiter in values { waiter.resume(throwing: error) }
    }
}

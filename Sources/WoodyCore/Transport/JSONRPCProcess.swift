import Foundation

/// Bidirectional JSON-RPC 2.0 over the same byte framing used by LSP.
public final class JSONRPCProcess: @unchecked Sendable {
    public var onNotification: ((String, Any?) -> Void)?
    public var onRequest: ((String, Any?) async throws -> Any)?
    public var onStderr: ((String) -> Void)?
    public var onExit: ((Int32) -> Void)?
    private let connection: FramedProcessConnection
    private let lock = NSLock()
    private var sequence = 0
    private var pending: [String: CheckedContinuation<Any, Error>] = [:]
    public var pid: Int32? { connection.pid }
    public var isRunning: Bool { connection.isRunning }

    public init(configuration: RPCProcessConfiguration) {
        connection = FramedProcessConnection(configuration: configuration)
        connection.onMessage = { [weak self] object in self?.receive(object) }
        connection.onStderr = { [weak self] text in self?.onStderr?(text) }
        connection.onExit = { [weak self] status in
            self?.failAll(RPCError.terminated(status)); self?.onExit?(status)
        }
        connection.onError = { [weak self] error in self?.failAll(error) }
    }

    public func start() throws { try connection.start() }

    public func request(_ method: String, params: Any? = nil, timeout: TimeInterval = 20) async throws -> Any {
        let id = nextRequestID()
        let cancellation = RequestCancellation()
        return try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                lock.lock(); pending[id] = continuation; lock.unlock()
                do {
                    var message: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
                    if let params { message["params"] = params }
                    try connection.send(message)
                    cancellation.install { [weak self] in self?.cancel(id) }
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { [weak self] in
                        guard let self, let pending = self.take(id) else { return }
                        try? self.notify("$/cancelRequest", params: ["id": id])
                        pending.resume(throwing: RPCError.timeout(method))
                    }
                } catch { take(id)?.resume(throwing: error) }
            }
        }, onCancel: { cancellation.cancel() })
    }

    public func notify(_ method: String, params: Any? = nil) throws {
        var message: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if let params { message["params"] = params }
        try connection.send(message)
    }

    public func stop() { failAll(RPCError.notRunning); connection.stop() }

    private func nextRequestID() -> String {
        lock.lock(); defer { lock.unlock() }
        sequence += 1
        return "woody:\(sequence)"
    }

    private func cancel(_ id: String) {
        guard let continuation = take(id) else { return }
        try? notify("$/cancelRequest", params: ["id": id])
        continuation.resume(throwing: CancellationError())
    }

    private func take(_ id: String) -> CheckedContinuation<Any, Error>? {
        lock.lock(); defer { lock.unlock() }
        return pending.removeValue(forKey: id)
    }

    private func failAll(_ error: Error) {
        lock.lock(); let waiting = pending.values; pending.removeAll(); lock.unlock()
        for continuation in waiting { continuation.resume(throwing: error) }
    }

    private func receive(_ object: [String: Any]) {
        if let method = object["method"] as? String {
            guard let id = object["id"] else { onNotification?(method, object["params"]); return }
            Task { [weak self] in
                guard let self else { return }
                do {
                    guard let handler = self.onRequest else {
                        try self.connection.send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]]); return
                    }
                    let result = try await handler(method, object["params"])
                    try self.connection.send(["jsonrpc": "2.0", "id": id, "result": result])
                } catch {
                    let code: Int
                    if case RPCError.remote(let remoteCode, _, _) = error { code = remoteCode } else { code = -32603 }
                    try? self.connection.send(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": error.localizedDescription]])
                }
            }
            return
        }
        guard let value = object["id"] else { return }
        let id = (value as? String) ?? (value as? NSNumber)?.stringValue ?? ""
        guard let continuation = take(id) else { return }
        if let error = object["error"] as? [String: Any] {
            continuation.resume(throwing: RPCError.remote(error["code"] as? Int ?? -32603, error["message"] as? String ?? "Server error", error["data"]))
        } else if let result = object["result"] {
            continuation.resume(returning: result)
        } else { continuation.resume(throwing: RPCError.invalidResponse) }
    }

    deinit { stop() }
}

private final class RequestCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var action: (() -> Void)?
    func install(_ action: @escaping () -> Void) {
        lock.lock(); self.action = action; let execute = cancelled; lock.unlock()
        if execute { action() }
    }
    func cancel() {
        lock.lock(); cancelled = true; let action = action; lock.unlock()
        action?()
    }
}

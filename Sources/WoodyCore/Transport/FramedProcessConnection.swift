import Foundation
import Darwin

/// A bounded, asynchronous stdio connection; callbacks run off the main thread.
public final class FramedProcessConnection: @unchecked Sendable {
    public var onMessage: (([String: Any]) -> Void)?
    public var onStderr: ((String) -> Void)?
    public var onExit: ((Int32) -> Void)?
    public var onError: ((Error) -> Void)?
    private let configuration: RPCProcessConfiguration
    private let stateLock = NSLock()
    private let readQueue = DispatchQueue(label: "woody.protocol.read", qos: .userInitiated)
    private let writeQueue = DispatchQueue(label: "woody.protocol.write", qos: .userInitiated)
    private var process: Process?
    private var input: Pipe?
    private var output: Pipe?
    private var errors: Pipe?
    private var framer = ContentLengthFramer()
    private var closing = false
    private var queuedBytes = 0
    public var pid: Int32? { stateLock.lock(); defer { stateLock.unlock() }; return process?.processIdentifier }
    public var isRunning: Bool { stateLock.lock(); defer { stateLock.unlock() }; return process?.isRunning == true && !closing }

    public init(configuration: RPCProcessConfiguration) { self.configuration = configuration }

    public func start() throws {
        stateLock.lock()
        defer { stateLock.unlock() }
        if process?.isRunning == true { return }
        let child = Process(), stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        child.executableURL = configuration.executable
        child.arguments = configuration.arguments
        child.currentDirectoryURL = configuration.workingDirectory
        if let environment = configuration.environment { child.environment = environment }
        child.standardInput = stdin
        child.standardOutput = stdout
        child.standardError = stderr
        closing = false
        framer = ContentLengthFramer()
        process = child; input = stdin; output = stdout; errors = stderr
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            self?.readQueue.async { [weak self] in
                guard let self else { return }
                do { for object in try self.framer.append(data) { self.onMessage?(object) } }
                catch { self.onError?(error); self.stop() }
            }
        }
        stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            self?.onStderr?(String(decoding: data, as: UTF8.self))
        }
        child.terminationHandler = { [weak self] child in
            self?.readQueue.async { [weak self] in self?.onExit?(child.terminationStatus) }
        }
        do { try child.run() }
        catch {
            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil
            process = nil; input = nil; output = nil; errors = nil
            throw error
        }
    }

    /// Serializes and queues a frame; pipe writes never block the UI thread.
    public func send(_ object: [String: Any]) throws {
        let frame = try ContentLengthFramer.encode(object)
        stateLock.lock()
        let pipe = input
        let available = process?.isRunning == true && !closing
        let hasCapacity = queuedBytes + frame.count <= 16 * 1024 * 1024
        if available && hasCapacity { queuedBytes += frame.count }
        stateLock.unlock()
        guard available, let pipe else { throw RPCError.notRunning }
        guard hasCapacity else { onError?(RPCError.queueFull); stop(); throw RPCError.queueFull }
        writeQueue.async { [weak self] in
            defer { self?.finishedWriting(frame.count) }
            do { try pipe.fileHandleForWriting.write(contentsOf: frame) }
            catch { self?.onError?(error) }
        }
    }

    private func finishedWriting(_ count: Int) {
        stateLock.lock(); queuedBytes = max(0, queuedBytes - count); stateLock.unlock()
    }

    public func stop() {
        stateLock.lock()
        if closing { stateLock.unlock(); return }
        closing = true
        let child = process
        let stdin = input
        let stdout = output
        let stderr = errors
        stateLock.unlock()
        try? stdin?.fileHandleForWriting.close()
        stdout?.fileHandleForReading.readabilityHandler = nil
        stderr?.fileHandleForReading.readabilityHandler = nil
        if child?.isRunning == true { child?.terminate() }
        if let child {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
                if child.isRunning { kill(child.processIdentifier, SIGKILL) }
            }
        }
    }

    deinit { stop() }
}

import Foundation

public enum FramingError: LocalizedError {
    case malformedHeader, messageTooLarge, invalidJSON
    public var errorDescription: String? {
        switch self {
        case .malformedHeader: return "The language/debug server sent an invalid Content-Length header."
        case .messageTooLarge: return "A server message exceeded the 64 MiB transport limit."
        case .invalidJSON: return "The server sent a non-object JSON message."
        }
    }
}

/// Shared byte framing only. JSON-RPC and DAP retain separate message models.
public struct ContentLengthFramer {
    private var buffer = Data()
    private var expectedLength: Int?
    public static let maximumMessageBytes = 64 * 1024 * 1024
    public init() {}

    public static func encode(_ object: [String: Any]) throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed])
        guard body.count <= maximumMessageBytes else { throw FramingError.messageTooLarge }
        var result = Data("Content-Length: \(body.count)\r\n\r\n".utf8)
        result.append(body)
        return result
    }

    public mutating func append(_ data: Data) throws -> [[String: Any]] {
        buffer.append(data)
        var messages = [[String: Any]]()
        while true {
            if expectedLength == nil {
                guard let range = buffer.range(of: Data([13, 10, 13, 10])) else {
                    if buffer.count > 16 * 1024 { throw FramingError.malformedHeader }
                    break
                }
                guard let header = String(data: buffer[..<range.lowerBound], encoding: .ascii) else {
                    throw FramingError.malformedHeader
                }
                var length: Int?
                for line in header.components(separatedBy: "\r\n") {
                    let parts = line.split(separator: ":", maxSplits: 1)
                    if parts.count == 2 && parts[0].lowercased() == "content-length" {
                        length = Int(parts[1].trimmingCharacters(in: .whitespaces))
                    }
                }
                guard let count = length, count >= 0 else { throw FramingError.malformedHeader }
                guard count <= Self.maximumMessageBytes else { throw FramingError.messageTooLarge }
                expectedLength = count
                buffer.removeSubrange(..<range.upperBound)
            }
            guard let length = expectedLength, buffer.count >= length else { break }
            let body = Data(buffer.prefix(length))
            buffer.removeFirst(length)
            expectedLength = nil
            guard let object = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                throw FramingError.invalidJSON
            }
            messages.append(object)
        }
        return messages
    }
}

public struct RPCProcessConfiguration {
    public var executable: URL
    public var arguments: [String]
    public var workingDirectory: URL?
    public var environment: [String: String]?
    public init(executable: URL, arguments: [String] = [], workingDirectory: URL? = nil, environment: [String: String]? = nil) {
        self.executable = executable
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.environment = environment
    }
}

public enum RPCError: LocalizedError {
    case notRunning, terminated(Int32), timeout(String), remote(Int, String, Any?), invalidResponse, queueFull
    public var errorDescription: String? {
        switch self {
        case .notRunning: return "The server is not running."
        case .terminated(let code): return "The server exited with code \(code)."
        case .timeout(let method): return "The server did not answer \(method) in time."
        case .remote(_, let message, _): return message
        case .invalidResponse: return "The server returned an invalid response."
        case .queueFull: return "The server stopped consuming messages; its pending queue reached the 16 MiB limit. Restart the server to reconnect."
        }
    }
}

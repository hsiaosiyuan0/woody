import Foundation

public struct LaunchConfiguration: Codable, Identifiable {
    public var id: String
    public var name: String
    public var type: String
    public var request: String
    public var preLaunchTask: String?
    public var program: String?
    public var cwd: String?
    public var args: [String]?
    public var env: [String: String?]?
    public var toolchainId: String?
    public var deviceId: String?
    public var stopOnEntry: Bool?
    public var console: String?
    public var adapterConfig: [String: TaskValue]?
    public init(id: String = "debug.default", name: String = "Debug", type: String = "woody.lldb", request: String = "launch", preLaunchTask: String? = nil, program: String? = nil, cwd: String? = nil, args: [String] = [], stopOnEntry: Bool = false, adapterConfig: [String: TaskValue] = [:]) {
        self.id = id; self.name = name; self.type = type; self.request = request
        self.preLaunchTask = preLaunchTask; self.program = program; self.cwd = cwd; self.args = args; self.stopOnEntry = stopOnEntry; self.adapterConfig = adapterConfig
    }
    public static func load(workspace: URL) throws -> [LaunchConfiguration] {
        struct File: Codable { var version: String; var configurations: [LaunchConfiguration] }
        let url = workspace.appendingPathComponent(".woody/launch.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        guard file.version == "1" else { throw DebugServiceError.configuration("Unsupported launch.json version") }
        return file.configurations
    }
}

public enum DebugSessionState: String { case inactive, starting, running, stopped, terminating, failed }
public enum DebugServiceError: LocalizedError {
    case configuration(String), adapter(String), disconnected, timeout(String)
    public var errorDescription: String? {
        switch self {
        case .configuration(let text): return text
        case .adapter(let text): return text
        case .disconnected: return "Debug adapter disconnected."
        case .timeout(let command): return "Debug adapter timed out during \(command)."
        }
    }
}
public struct DebugThread: Identifiable {
    public var id: Int
    public var name: String
    init(_ object: [String: Any]) { id = object["id"] as? Int ?? 0; name = object["name"] as? String ?? "Thread" }
}
public struct DebugStackFrame: Identifiable {
    public var id: Int
    public var name: String
    public var path: String?
    /// DAP positions are one-based. Convert to editor zero-based only at the UI boundary.
    public var line: Int
    public var column: Int
    init(_ object: [String: Any]) {
        id = object["id"] as? Int ?? 0; name = object["name"] as? String ?? "Frame"
        path = (object["source"] as? [String: Any])?["path"] as? String
        line = object["line"] as? Int ?? 1; column = object["column"] as? Int ?? 1
    }
}
public struct DebugScope: Identifiable {
    public var id: Int { variablesReference }
    public var name: String
    public var variablesReference: Int
    public var expensive: Bool
    init(_ object: [String: Any]) { name = object["name"] as? String ?? "Scope"; variablesReference = object["variablesReference"] as? Int ?? 0; expensive = object["expensive"] as? Bool ?? false }
}
public struct DebugVariable: Identifiable {
    public var id: String { "\(name):\(variablesReference)" }
    public var name: String
    public var value: String
    public var type: String?
    public var variablesReference: Int
    public var indexedVariables: Int?
    public var namedVariables: Int?
    init(_ object: [String: Any]) {
        name = object["name"] as? String ?? ""; value = object["value"] as? String ?? ""; type = object["type"] as? String
        variablesReference = object["variablesReference"] as? Int ?? 0; indexedVariables = object["indexedVariables"] as? Int; namedVariables = object["namedVariables"] as? Int
    }
}
public struct DebugEvaluation {
    public var result: String
    public var type: String?
    public var variablesReference: Int
}
public struct SourceBreakpoint: Identifiable {
    public var id: Int
    public var verified: Bool
    public var line: Int
    public var message: String?
    init(_ object: [String: Any], fallbackLine: Int) { id = object["id"] as? Int ?? fallbackLine; verified = object["verified"] as? Bool ?? false; line = object["line"] as? Int ?? fallbackLine; message = object["message"] as? String }
}

public enum DebugAdapterTransport {
    case stdio(RPCProcessConfiguration)
    case tcp(host: String, port: UInt16)
}

/// Plugins can register an adapter independently of any BuildProvider.
public struct DebugAdapterDescriptor {
    public var transport: DebugAdapterTransport
    public var arguments: [String: Any]
    public init(transport: DebugAdapterTransport, arguments: [String: Any]) { self.transport = transport; self.arguments = arguments }
}

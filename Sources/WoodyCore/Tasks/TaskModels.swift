import Foundation

public enum TaskValue: Codable, Equatable {
    case string(String), number(Double), bool(Bool), array([TaskValue]), object([String: TaskValue]), null
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([TaskValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: TaskValue].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
    public var string: String? { if case .string(let v) = self { return v }; return nil }
    public var bool: Bool? { if case .bool(let v) = self { return v }; return nil }
    public var int: Int? { if case .number(let v) = self { return Int(v) }; return nil }
    public var strings: [String]? { if case .array(let v) = self { return v.compactMap(\.string) }; return nil }
    public var object: [String: TaskValue]? { if case .object(let v) = self { return v }; return nil }
    public var any: Any {
        switch self {
        case .string(let v): return v
        case .number(let v): return v
        case .bool(let v): return v
        case .array(let v): return v.map(\.any)
        case .object(let v): return v.mapValues(\.any)
        case .null: return NSNull()
        }
    }
    public static func from(_ value: Any) -> TaskValue {
        if value is NSNull { return .null }
        if let v = value as? String { return .string(v) }
        if let v = value as? NSNumber {
            if CFGetTypeID(v) == CFBooleanGetTypeID() { return .bool(v.boolValue) }
            return .number(v.doubleValue)
        }
        if let v = value as? [Any] { return .array(v.map(from)) }
        if let v = value as? [String: Any] { return .object(v.mapValues(from)) }
        return .null
    }
}

import CoreFoundation

public struct ProviderTask: Codable {
    public var providerId: String
    public var action: String
    public var target: String?
    public var buildConfiguration: String?
    public var options: [String: TaskValue]?
    public init(providerId: String, action: String = "build", target: String? = nil, buildConfiguration: String? = "debug", options: [String: TaskValue]? = nil) {
        self.providerId = providerId; self.action = action; self.target = target; self.buildConfiguration = buildConfiguration; self.options = options
    }
}

public struct WorkspaceTask: Codable, Identifiable {
    public var id: String
    public var label: String
    public var kind: String
    public var command: String?
    public var args: [String]?
    public var providerTask: ProviderTask?
    public var cwd: String?
    public var env: [String: String?]?
    public var toolchainId: String?
    public var dependsOn: [String]?
    public var lifetime: String?
    public var output: String?
    public var resourceLocks: [TaskResourceLock]?
    public var readiness: TaskReadiness?
    public var problemMatchers: [String]?
    public init(id: String, label: String, provider: ProviderTask, dependsOn: [String] = [], output: String = "pipe") {
        self.id = id; self.label = label; self.kind = "provider"; self.providerTask = provider
        self.dependsOn = dependsOn; self.output = output
    }
    public init(id: String, label: String, command: String, args: [String] = [], cwd: String? = nil) {
        self.id = id; self.label = label; self.kind = "process"; self.command = command; self.args = args; self.cwd = cwd
    }
}

public struct TaskResourceLock: Codable { public var key: String; public var mode: String }
public struct TaskReadiness: Codable { public var pattern: String; public var timeoutMs: Int }
public struct TaskConfiguration: Codable { public var version: String; public var tasks: [WorkspaceTask] }

public struct BuildArtifact: Codable, Identifiable {
    public var artifactId: String
    public var buildRunId: String
    public var taskId: String
    public var role: String
    public var kind: String
    public var uri: String
    public var targetTriple: String?
    public var toolchainId: String
    public var buildConfiguration: String
    public var debuggable: Bool
    public var metadata: [String: TaskValue]?
    public var id: String { artifactId }
    public var url: URL? { URL(string: uri) }
    public init(runID: String, taskID: String, role: String, kind: String, url: URL, toolchain: String, configuration: String = "debug", debuggable: Bool = true) {
        self.artifactId = "\(runID):\(taskID):\(role):\(url.lastPathComponent)"; self.buildRunId = runID; self.taskId = taskID
        self.role = role; self.kind = kind; self.uri = url.absoluteString; self.toolchainId = toolchain
        self.buildConfiguration = configuration; self.debuggable = debuggable
    }
}

public struct BuildResult {
    public let runID: String
    public let artifacts: [BuildArtifact]
    public let exitCode: Int32
    public var executable: URL? { artifacts.first { $0.role == "executable" }?.url }
    public init(runID: String, artifacts: [BuildArtifact], exitCode: Int32 = 0) { self.runID = runID; self.artifacts = artifacts; self.exitCode = exitCode }
}

public struct BuildDiagnostic: Identifiable {
    public let id = UUID()
    public var url: URL
    public var line: Int
    public var column: Int
    public var severity: String
    public var message: String
    public var taskID: String
}

public enum TaskRunState: Equatable {
    case idle, resolving(String), waiting(String), running(String), ready(String), succeeded(String), failed(String), cancelled
    public var displayName: String {
        switch self {
        case .idle: return "Ready"
        case .resolving(let s): return "Resolving \(s)"
        case .waiting(let s): return "Waiting: \(s)"
        case .running(let s): return "Running \(s)"
        case .ready(let s): return "Ready: \(s)"
        case .succeeded(let s): return "Completed \(s)"
        case .failed(let s): return s
        case .cancelled: return "Cancelled"
        }
    }
    public var isRunning: Bool {
        switch self { case .resolving, .waiting, .running, .ready: return true; default: return false }
    }
}

public enum TaskServiceError: LocalizedError {
    case configuration(String), missingTool(String), processFailed(String, Int32), cancelled, resourceBusy(String)
    public var errorDescription: String? {
        switch self {
        case .configuration(let s): return s
        case .missingTool(let s): return "Tool unavailable: \(s). Configure its executable path in Toolchains."
        case .processFailed(let s, let code): return "\(s) exited with status \(code)."
        case .cancelled: return "Task cancelled."
        case .resourceBusy(let s): return "Resource already in use: \(s)"
        }
    }
}

public struct TaskProcessSpecification: Sendable {
    public var executable: String
    public var arguments: [String]
    public var directory: URL
    public var environment: [String: String]
    public var usePTY: Bool
    public init(executable: String, arguments: [String] = [], directory: URL, environment: [String: String] = ProcessInfo.processInfo.environment, usePTY: Bool = false) {
        self.executable = executable; self.arguments = arguments; self.directory = directory; self.environment = environment; self.usePTY = usePTY
    }
}

public struct TaskProviderContext {
    public var runID: String
    public var taskID: String
    public var workspace: URL
    public var currentFile: URL?
    public var selectedDevice: String?
    public var environment: [String: String]
    public var request: ProviderTask
}

public struct ResolvedTaskPlan {
    public var processes: [TaskProcessSpecification]
    public var artifactPaths: [(role: String, kind: String, url: URL)]
    public var resourceKeys: [String]
    public init(processes: [TaskProcessSpecification], artifactPaths: [(role: String, kind: String, url: URL)] = [], resourceKeys: [String] = []) {
        self.processes = processes; self.artifactPaths = artifactPaths; self.resourceKeys = resourceKeys
    }
}

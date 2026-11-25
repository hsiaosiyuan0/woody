import Foundation

public actor LSPClient {
    public let descriptor: LanguageServerDescriptor
    public let workspaceRoot: URL
    public private(set) var capabilities: [String: Any] = [:]
    public private(set) var textSyncKind = 2
    public private(set) var ready = false
    private let rpc: JSONRPCProcess
    private var startup: Task<Void, Error>?
    private var diagnosticsHandler: ((URL, [LSPDiagnostic], Int?) -> Void)?
    private var statusHandler: ((String) -> Void)?
    private var applyEditHandler: (([String: Any]) async -> Bool)?
    private var logHandler: ((String) -> Void)?
    private var documentVersions: [String: Int] = [:]
    public var processIdentifier: Int32? { rpc.pid }
    public init(descriptor: LanguageServerDescriptor, workspaceRoot: URL,
                onDiagnostics: ((URL, [LSPDiagnostic], Int?) -> Void)? = nil, onStatus: ((String) -> Void)? = nil,
                onApplyEdit: (([String: Any]) async -> Bool)? = nil, onLog: ((String) -> Void)? = nil) {
        self.descriptor = descriptor; self.workspaceRoot = workspaceRoot
        diagnosticsHandler = onDiagnostics; statusHandler = onStatus; applyEditHandler = onApplyEdit; logHandler = onLog
        rpc = JSONRPCProcess(configuration: RPCProcessConfiguration(executable: descriptor.executable, arguments: descriptor.arguments,
                                                                  workingDirectory: workspaceRoot, environment: descriptor.environment))
    }

    public func start() async throws {
        if ready { return }
        if let startup { return try await startup.value }
        let task = Task { try await initialize() }
        startup = task
        do { try await task.value; startup = nil }
        catch { startup = nil; rpc.stop(); throw error }
    }

    private func initialize() async throws {
        statusHandler?("Starting \(descriptor.kind.title)…")
        rpc.onNotification = { [weak self] method, params in Task { await self?.notification(method, params: params) } }
        rpc.onRequest = { [weak self] method, params in
            guard let self else { return NSNull() }
            return try await self.serverRequest(method, params: params)
        }
        rpc.onStderr = { [weak self] text in
            Task { await self?.log(text) }
            if text.localizedCaseInsensitiveContains("fatal") { Task { await self?.report(text.trimmingCharacters(in: .whitespacesAndNewlines)) } }
        }
        rpc.onExit = { [weak self] status in Task { await self?.exited(status) } }
        try rpc.start()
        let initialize: [String: Any] = [
            "processId": Int(ProcessInfo.processInfo.processIdentifier),
            "clientInfo": ["name": "Woody", "version": "0.1.0"],
            "rootUri": workspaceRoot.absoluteString,
            "workspaceFolders": [["uri": workspaceRoot.absoluteString, "name": workspaceRoot.lastPathComponent]],
            "initializationOptions": descriptor.initializationOptions,
            "capabilities": [
                "general": ["positionEncodings": ["utf-16"]],
                "workspace": ["configuration": true, "workspaceFolders": true, "applyEdit": applyEditHandler != nil,
                              "didChangeWatchedFiles": ["dynamicRegistration": false],
                              "workspaceEdit": ["documentChanges": true, "failureHandling": "abort"]],
                "textDocument": [
                    "synchronization": ["dynamicRegistration": false, "willSave": false, "didSave": true],
                    "completion": ["completionItem": ["snippetSupport": true, "documentationFormat": ["markdown", "plaintext"], "resolveSupport": ["properties": ["documentation", "detail", "additionalTextEdits"]]], "contextSupport": true],
                    "hover": ["contentFormat": ["markdown", "plaintext"]],
                    "definition": ["linkSupport": true],
                    "publishDiagnostics": ["relatedInformation": true, "versionSupport": true, "tagSupport": ["valueSet": [1, 2]]],
                    "diagnostic": ["dynamicRegistration": false, "relatedDocumentSupport": false],
                    "rename": ["prepareSupport": true],
                    "codeAction": ["codeActionLiteralSupport": ["codeActionKind": ["valueSet": ["quickfix", "refactor", "source.organizeImports"]]], "resolveSupport": ["properties": ["edit"]]]
                ],
                "window": ["workDoneProgress": true]
            ]
        ]
        let result = try await rpc.request("initialize", params: initialize, timeout: 30) as? [String: Any] ?? [:]
        capabilities = result["capabilities"] as? [String: Any] ?? [:]
        if let encoding = capabilities["positionEncoding"] as? String, encoding != "utf-16" { throw LanguageServiceError.incompatibleEncoding(encoding) }
        if let sync = capabilities["textDocumentSync"] as? Int { textSyncKind = sync }
        else if let sync = capabilities["textDocumentSync"] as? [String: Any] { textSyncKind = sync["change"] as? Int ?? 0 }
        try rpc.notify("initialized", params: [:])
        if !descriptor.settings.isEmpty { try rpc.notify("workspace/didChangeConfiguration", params: ["settings": descriptor.settings]) }
        ready = true
        statusHandler?("\(descriptor.kind.title) ready")
    }

    public func request(_ method: String, params: Any? = nil, timeout: TimeInterval = 15) async throws -> Any {
        // A restarted server must first receive all didOpen snapshots from the
        // manager. Never silently respawn here and query an empty new session.
        guard ready else { throw RPCError.notRunning }
        return try await rpc.request(method, params: params, timeout: timeout)
    }
    public func notify(_ method: String, params: Any? = nil) throws { try rpc.notify(method, params: params) }
    public func openDocument(uri: URL, languageID: String, text: String, version: Int) throws {
        try rpc.notify("textDocument/didOpen", params: ["textDocument": ["uri": uri.absoluteString, "languageId": languageID, "version": version, "text": text]])
        documentVersions[uri.absoluteString] = version
    }
    public func changeDocument(uri: URL, version: Int, changes: [LSPContentChange]) throws {
        guard version > (documentVersions[uri.absoluteString] ?? -1) else { return }
        try rpc.notify("textDocument/didChange", params: ["textDocument": ["uri": uri.absoluteString, "version": version], "contentChanges": changes.map(\.json)])
        documentVersions[uri.absoluteString] = version
    }
    public func closeDocument(uri: URL) throws {
        try rpc.notify("textDocument/didClose", params: ["textDocument": ["uri": uri.absoluteString]])
        documentVersions.removeValue(forKey: uri.absoluteString)
    }
    public func supports(_ capability: String) -> Bool {
        if let value = capabilities[capability] as? Bool { return value }
        return capabilities[capability] != nil && !(capabilities[capability] is NSNull)
    }
    public func pullDiagnostics(uri: URL) async {
        guard supports("diagnosticProvider") else { return }
        let requestedVersion=documentVersions[uri.absoluteString]
        do {
            let result = try await request("textDocument/diagnostic", params: ["textDocument": ["uri": uri.absoluteString]], timeout: 10) as? [String: Any]
            if let items = result?["items"] as? [Any] { diagnosticsHandler?(uri, Array(items.prefix(1000)).compactMap(LSPDiagnostic.init), requestedVersion) }
        } catch { /* A later push/change can recover; diagnostics errors must not interrupt input. */ }
    }
    public func shutdown() async {
        if ready { _ = try? await rpc.request("shutdown", timeout: 2); try? rpc.notify("exit") }
        ready = false; startup?.cancel(); startup = nil
        rpc.stop()
    }
    private func report(_ status: String) { statusHandler?(status) }
    private func log(_ text: String) { logHandler?("[\(descriptor.kind.rawValue)] \(text)") }
    private func exited(_ status: Int32) { ready = false; statusHandler?("\(descriptor.kind.title) stopped (\(status))") }

    private func notification(_ method: String, params: Any?) {
        guard let value = params as? [String: Any] else { return }
        switch method {
        case "textDocument/publishDiagnostics":
            guard let raw = value["uri"] as? String, let uri = URL(string: raw), let items = value["diagnostics"] as? [Any] else { return }
            diagnosticsHandler?(uri, Array(items.prefix(1000)).compactMap(LSPDiagnostic.init), value["version"] as? Int)
        case "$/progress":
            if let progress = value["value"] as? [String: Any], let title = progress["title"] as? String { statusHandler?(title) }
            else if let progress = value["value"] as? [String: Any], progress["kind"] as? String == "end" { statusHandler?("\(descriptor.kind.title) ready") }
        case "window/showMessage":
            if let text = value["message"] as? String { statusHandler?(text) }
        case "window/logMessage":
            if let text = value["message"] as? String { logHandler?("[\(descriptor.kind.rawValue)] \(text)\n") }
        default: break
        }
    }

    private func serverRequest(_ method: String, params: Any?) async throws -> Any {
        switch method {
        case "workspace/configuration":
            let items = (params as? [String: Any])?["items"] as? [[String: Any]] ?? []
            return items.map { item -> Any in
                guard let section = item["section"] as? String, !section.isEmpty else { return descriptor.settings }
                var value: Any = descriptor.settings
                for part in section.split(separator: ".") { value = (value as? [String: Any])?[String(part)] ?? NSNull() }
                return value
            }
        case "workspace/workspaceFolders": return [["uri": workspaceRoot.absoluteString, "name": workspaceRoot.lastPathComponent]]
        case "window/workDoneProgress/create", "client/registerCapability", "client/unregisterCapability": return NSNull()
        case "workspace/applyEdit":
            guard let edit = (params as? [String: Any])?["edit"] as? [String: Any], let applyEditHandler else {
                return ["applied": false, "failureReason": "This editor has no active workspace edit handler."]
            }
            return ["applied": await applyEditHandler(edit)]
        case "window/showMessageRequest": return NSNull()
        case "workspace/semanticTokens/refresh", "workspace/codeLens/refresh", "workspace/inlayHint/refresh", "workspace/diagnostic/refresh": return NSNull()
        default: throw RPCError.remote(-32601, "Woody does not implement \(method)", nil)
        }
    }
}

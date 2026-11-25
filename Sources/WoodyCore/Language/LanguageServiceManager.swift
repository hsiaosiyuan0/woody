import Foundation

/// Owns one server session per compatible workspace/provider configuration.
/// It does not retain another full copy of each document: incremental changes go
/// directly to the server and a full snapshot is requested only for full-sync.
public actor LanguageServiceManager {
    public typealias DiagnosticsHandler = (URL, [LSPDiagnostic], Int?) -> Void
    public typealias StatusHandler = (LanguageServerKind, String) -> Void
    public typealias FullTextProvider = () async throws -> String
    public typealias SnapshotProvider = () async throws -> LSPDocumentSnapshot
    private struct Document {
        var sessionKey: String
        var languageID: String
        var version: Int
        var tail: Task<Void, Error>
        var fullTextProvider: FullTextProvider?
        var snapshotProvider: SnapshotProvider?
    }
    private struct Session {
        var kind: LanguageServerKind
        var generation: UUID
        var client: LSPClient
        var task: Task<LSPClient, Error>
        var lastUsed: Date
    }
    private var locator: LanguageServerLocator
    private var documents: [String: Document] = [:]
    private var sessions: [String: Session] = [:]
    private var contributedServers: [String: LanguageServerDescriptor] = [:]
    private var diagnosticsHandler: DiagnosticsHandler?
    private var statusHandler: StatusHandler?
    private var applyEditHandler: (([String: Any]) async -> Bool)?
    private var logHandler: ((String) -> Void)?
    private var idleTask: Task<Void, Never>?
    private var diagnosticTasks: [String: Task<Void, Never>] = [:]
    private var closingDocuments: [String: (UUID, Task<Void, Never>)] = [:]

    public init(locator: LanguageServerLocator = LanguageServerLocator(), onDiagnostics: DiagnosticsHandler? = nil,
                onStatus: StatusHandler? = nil, onApplyEdit: (([String: Any]) async -> Bool)? = nil, onLog: ((String) -> Void)? = nil) {
        self.locator = locator; diagnosticsHandler = onDiagnostics; statusHandler = onStatus; applyEditHandler = onApplyEdit; logHandler = onLog
    }

    public func setCallbacks(onDiagnostics: DiagnosticsHandler? = nil, onStatus: StatusHandler? = nil,
                             onApplyEdit: (([String: Any]) async -> Bool)? = nil, onLog: ((String) -> Void)? = nil) {
        diagnosticsHandler = onDiagnostics; statusHandler = onStatus; applyEditHandler = onApplyEdit; logHandler = onLog
    }
    public func configure(locator: LanguageServerLocator) async { await restartAll(); self.locator = locator }
    public func installServer(_ kind: LanguageServerKind) async throws -> URL {
        await stopSessions(kind: kind)
        let logger = logHandler
        statusHandler?(kind, "Installing \(kind.title)…")
        do {
            let executable = try await LanguageToolInstaller.install(kind, onLog: logger)
            locator.overrides[kind] = executable.path
            statusHandler?(kind, "\(kind.title) installed")
            return executable
        } catch {
            statusHandler?(kind, "Installation failed: \(error.localizedDescription)")
            throw error
        }
    }
    public func setServerPath(_ path: String?, for kind: LanguageServerKind) async {
        guard locator.overrides[kind] != path else { return }
        locator.overrides[kind] = path
        await stopSessions(kind: kind)
    }
    public func setPythonInterpreter(_ path: String?) async {
        guard locator.pythonInterpreter != path else { return }
        locator.pythonInterpreter = path
        await stopSessions(kind: .python)
    }
    public func addResourceDirectory(_ url: URL) { locator.extraResourceDirectories.append(url) }
    public func toolStatuses(workspaceRoot: URL) -> [LanguageToolStatus] { locator.statuses(workspaceRoot: workspaceRoot) }
    public func registerServer(_ descriptor: LanguageServerDescriptor, languageIDs: [String]) {
        for languageID in languageIDs { contributedServers[languageID] = descriptor }
    }
    public func unregisterServer(id: String) async {
        contributedServers = contributedServers.filter { $0.value.id != id }
        for key in Array(sessions.keys) where key.contains("|\(id)|") { await removeSession(key) }
    }

    public func openDocument(uri: URL, languageID: String? = nil, text: String, version: Int, workspaceRoot: URL,
                             fullTextProvider: FullTextProvider? = nil, snapshotProvider: SnapshotProvider? = nil) async throws {
        if let (_, closing) = closingDocuments[uri.absoluteString] { await closing.value }
        let languageID = languageID ?? LanguageIdentifier.forFile(uri)
        guard let kind = contributedServers[languageID]?.kind ?? LanguageServerKind.forLanguage(languageID) else { return }
        guard let descriptor = contributedServers[languageID] ?? locator.locate(kind, workspaceRoot: workspaceRoot) else {
            statusHandler?(kind, "\(kind.title): not installed")
            throw LanguageServiceError.unavailable(kind)
        }
        let key = workspaceRoot.standardizedFileURL.path + "|" + descriptor.id + "|" + descriptor.executable.path
        if let previous = documents[uri.absoluteString] {
            if previous.sessionKey == key { return }
            await closeDocument(uri: uri)
        }
        let session = obtainSession(key: key, descriptor: descriptor, workspaceRoot: workspaceRoot)
        let opening = Task {
            let client = try await session.value
            try await client.openDocument(uri: uri, languageID: languageID, text: text, version: version)
        }
        documents[uri.absoluteString] = Document(sessionKey: key, languageID: languageID, version: version, tail: opening,
                                                fullTextProvider: fullTextProvider, snapshotProvider: snapshotProvider)
        do {
            try await opening.value
            scheduleDiagnostics(uri: uri, session: session)
        } catch {
            documents.removeValue(forKey: uri.absoluteString)
            sessions.removeValue(forKey: key)
            statusHandler?(kind, "\(kind.title): \(error.localizedDescription)")
            throw error
        }
    }

    public func changeDocument(uri: URL, version: Int, changes: [LSPContentChange], fullText: String? = nil) async throws {
        guard var document = documents[uri.absoluteString], let session = sessions[document.sessionKey]?.task else { return }
        guard version > document.version else { return }
        let prior = document.tail
        let getText = document.fullTextProvider
        let getSnapshot = document.snapshotProvider
        let task = Task {
            try await prior.value
            let client = try await session.value
            let sync = await client.textSyncKind
            if sync == 0 { return }
            if sync == 1 {
                if let getSnapshot {
                    let snapshot = try await getSnapshot()
                    try await client.changeDocument(uri: uri, version: snapshot.version, changes: [LSPContentChange(text: snapshot.text)])
                } else if let fullText {
                    try await client.changeDocument(uri: uri, version: version, changes: [LSPContentChange(text: fullText)])
                } else if changes.count == 1 && changes[0].range == nil {
                    try await client.changeDocument(uri: uri, version: version, changes: changes)
                } else if let getText {
                    let text = try await getText()
                    try await client.changeDocument(uri: uri, version: version, changes: [LSPContentChange(text: text)])
                } else { throw LanguageServiceError.noTextProvider }
            } else {
                try await client.changeDocument(uri: uri, version: version, changes: changes)
            }
        }
        document.version = version; document.tail = task
        documents[uri.absoluteString] = document
        sessions[document.sessionKey]?.lastUsed = Date()
        try await task.value
        scheduleDiagnostics(uri: uri, session: session)
    }
    public func changeDocument(uri: URL, text: String, version: Int) async throws {
        try await changeDocument(uri: uri, version: version, changes: [LSPContentChange(text: text)], fullText: text)
    }
    public func saveDocument(uri: URL) async throws {
        guard let document = documents[uri.absoluteString] else { return }
        try await document.tail.value
        let client = try await sessionFor(uri)
        try await client.notify("textDocument/didSave", params: ["textDocument": ["uri": uri.absoluteString]])
    }
    public func closeDocument(uri: URL) async {
        diagnosticTasks.removeValue(forKey: uri.absoluteString)?.cancel()
        guard let document = documents.removeValue(forKey: uri.absoluteString) else { return }
        let session = sessions[document.sessionKey]?.task
        let identifier = UUID()
        let closing = Task {
            _ = try? await document.tail.value
            if let session, let client = try? await session.value { try? await client.closeDocument(uri: uri) }
        }
        closingDocuments[uri.absoluteString] = (identifier, closing)
        await closing.value
        if closingDocuments[uri.absoluteString]?.0 == identifier { closingDocuments.removeValue(forKey: uri.absoluteString) }
        sessions[document.sessionKey]?.lastUsed = Date()
        diagnosticsHandler?(uri, [], nil)
    }

    public func completion(uri: URL, position: LSPPosition, triggerCharacter: String? = nil) async throws -> Any {
        var context: [String: Any] = ["triggerKind": triggerCharacter == nil ? 1 : 2]
        if let triggerCharacter { context["triggerCharacter"] = triggerCharacter }
        return try await requestDocument("textDocument/completion", uri: uri, extra: ["position": position.json, "context": context])
    }
    public func resolveCompletion(uri: URL, item: [String: Any]) async throws -> Any {
        let client = try await sessionFor(uri)
        return try await client.request("completionItem/resolve", params: item)
    }
    public func hover(uri: URL, position: LSPPosition) async throws -> Any {
        try await requestDocument("textDocument/hover", uri: uri, extra: ["position": position.json])
    }
    public func definition(uri: URL, position: LSPPosition) async throws -> [LSPLocation] {
        let result = try await requestDocument("textDocument/definition", uri: uri, extra: ["position": position.json])
        if let items = result as? [Any] { return items.compactMap(LSPLocation.init) }
        return LSPLocation(result).map { [$0] } ?? []
    }
    public func references(uri: URL, position: LSPPosition, includeDeclaration: Bool = true) async throws -> [LSPLocation] {
        let result = try await requestDocument("textDocument/references", uri: uri, extra: ["position": position.json, "context": ["includeDeclaration": includeDeclaration]])
        return (result as? [Any] ?? []).compactMap(LSPLocation.init)
    }
    public func format(uri: URL, tabSize: Int = 4, insertSpaces: Bool = true) async throws -> [LSPTextEdit] {
        let result = try await requestDocument("textDocument/formatting", uri: uri, extra: ["options": ["tabSize": tabSize, "insertSpaces": insertSpaces]])
        return (result as? [Any] ?? []).compactMap(LSPTextEdit.init)
    }
    public func rename(uri: URL, position: LSPPosition, newName: String) async throws -> [String: Any] {
        let result = try await requestDocument("textDocument/rename", uri: uri, extra: ["position": position.json, "newName": newName])
        return result as? [String: Any] ?? [:]
    }
    public func requestDocument(_ method: String, uri: URL, extra: [String: Any] = [:]) async throws -> Any {
        guard let document = documents[uri.absoluteString] else { throw LanguageServiceError.documentNotOpen }
        try await document.tail.value
        let client = try await sessionFor(uri)
        var params = extra; params["textDocument"] = ["uri": uri.absoluteString]
        return try await client.request(method, params: params)
    }
    public func refreshBuildConfiguration(workspaceRoot: URL) async {
        guard let descriptor=locator.locate(.clangd,workspaceRoot:workspaceRoot) else{return}
        let prefix=workspaceRoot.standardizedFileURL.path+"|"
        var keys=[String]()
        for (key,session) in sessions where key.hasPrefix(prefix) && session.kind == .clangd {
            let current=await session.client.descriptor
            if current.arguments != descriptor.arguments {keys.append(key)}
        }
        for key in keys {
            let uris=documents.filter{$0.value.sessionKey==key}.map(\.key)
            for raw in uris {
                documents.removeValue(forKey:raw)?.tail.cancel()
                diagnosticTasks.removeValue(forKey:raw)?.cancel()
                if let uri=URL(string:raw){diagnosticsHandler?(uri,[],nil)}
            }
            await removeSession(key)
        }
    }
    public func restartAll() async {
        for document in documents.values { document.tail.cancel() }
        documents.removeAll()
        for key in Array(sessions.keys) { await removeSession(key) }
    }
    public func shutdown() async {
        idleTask?.cancel(); idleTask = nil
        for task in diagnosticTasks.values { task.cancel() }; diagnosticTasks.removeAll()
        await restartAll()
    }

    private func sessionFor(_ uri: URL) async throws -> LSPClient {
        guard let document = documents[uri.absoluteString], let task = sessions[document.sessionKey]?.task else { throw LanguageServiceError.documentNotOpen }
        sessions[document.sessionKey]?.lastUsed = Date()
        return try await task.value
    }
    private func obtainSession(key: String, descriptor: LanguageServerDescriptor, workspaceRoot: URL) -> Task<LSPClient, Error> {
        if let session = sessions[key] { return session.task }
        let generation = UUID()
        let client = LSPClient(descriptor: descriptor, workspaceRoot: workspaceRoot,
                                   onDiagnostics: { [weak self] uri, diagnostics, version in
                Task { await self?.receiveDiagnostics(uri: uri, diagnostics: diagnostics, version: version, sessionKey: key, generation: generation) }
            }, onStatus: { [weak self] status in
                Task { await self?.receiveStatus(descriptor.kind, status: status, sessionKey: key, generation: generation) }
            }, onApplyEdit: { [weak self] edit in await self?.applyWorkspaceEdit(edit) ?? false }, onLog: { [weak self] text in Task { await self?.receiveLog(text) } })
        let task = Task {
            try await client.start()
            return client
        }
        sessions[key] = Session(kind: descriptor.kind, generation: generation, client: client, task: task, lastUsed: Date())
        if idleTask == nil {
            idleTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
                    await self?.reapIdleSessions()
                }
            }
        }
        return task
    }
    private func scheduleDiagnostics(uri: URL, session: Task<LSPClient, Error>) {
        diagnosticTasks.removeValue(forKey: uri.absoluteString)?.cancel()
        diagnosticTasks[uri.absoluteString] = Task {
            do {
                try await Task.sleep(nanoseconds: 350_000_000)
                let client = try await session.value
                if !Task.isCancelled { await client.pullDiagnostics(uri: uri) }
            } catch { }
        }
    }
    private func receiveDiagnostics(uri: URL, diagnostics: [LSPDiagnostic], version: Int?, sessionKey: String, generation: UUID) {
        guard let document = documents[uri.absoluteString], document.sessionKey == sessionKey,
              sessions[sessionKey]?.generation == generation else { return }
        if let version, version != document.version { return }
        diagnosticsHandler?(uri, diagnostics, version)
    }
    private func receiveStatus(_ kind: LanguageServerKind, status: String, sessionKey: String, generation: UUID) {
        guard sessions[sessionKey]?.generation == generation else { return }
        statusHandler?(kind, status)
    }
    private func applyWorkspaceEdit(_ edit: [String: Any]) async -> Bool { await applyEditHandler?(edit) ?? false }
    private func receiveLog(_ text: String) { logHandler?(text) }
    private func stopSessions(kind: LanguageServerKind) async {
        let keys = sessions.filter { $0.value.kind == kind }.map(\.key)
        let removedURIs = documents.filter { keys.contains($0.value.sessionKey) }.map(\.key)
        for key in keys { await removeSession(key) }
        documents = documents.filter { !keys.contains($0.value.sessionKey) }
        for rawURI in removedURIs { if let uri = URL(string: rawURI) { diagnosticsHandler?(uri, [], nil) } }
    }
    private func removeSession(_ key: String) async {
        guard let session = sessions.removeValue(forKey: key) else { return }
        session.task.cancel()
        await session.client.shutdown()
    }
    private func reapIdleSessions() async {
        let active = Set(documents.values.map(\.sessionKey))
        for (key, session) in sessions where !active.contains(key) && Date().timeIntervalSince(session.lastUsed) > 120 { await removeSession(key) }
    }
    deinit {
        idleTask?.cancel()
        for task in diagnosticTasks.values { task.cancel() }
    }
}

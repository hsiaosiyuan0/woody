import AppKit
import Combine
import WoodyCore

@MainActor final class WorkspaceModel: ObservableObject {
    @Published var workspace: URL?
    @Published var documents: [DocumentBuffer] = []
    @Published var activeID: String?
    @Published var sidebar = "files"
    @Published var sidebarVisible = true
    @Published var panelVisible = false
    @Published var panelTab = "Build"
    @Published var paletteVisible = false
    @Published var quickOpen = false
    @Published var settingsVisible = false
    @Published var settingsTab = "editor"
    @Published var errorMessage: String?
    @Published var rootItems: [FileItem] = []
    @Published var fileIndex: [URL] = []
    @Published var searchResults: [SearchHit] = []
    @Published var searching = false
    @Published var tasks: [WorkspaceTask] = []
    @Published var selectedTask = ""
    @Published var taskState = "Ready"
    @Published var taskRunning = false
    @Published var launches: [LaunchConfiguration] = []
    @Published var selectedLaunch = ""
    @Published var debugState = DebugSessionState.inactive
    @Published var stackFrames: [DebugStackFrame] = []
    @Published var debugScopes: [DebugScope] = []
    @Published var debugVariables: [DebugVariable] = []
    @Published var selectedFrame: Int?
    @Published var breakpoints: [String:[Int]] = [:]
    @Published var serialPorts: [String] = []
    @Published var selectedDevice = ""
    @Published var boardConfiguration = ""
    @Published var idfTargets: [String] = []
    @Published var selectedChip = ""
    @Published var splitCount = 1
    @Published var tools: [LanguageToolStatus] = []
    @Published var installingTool: String?
    let settings = SettingsStore()
    let status = EditorStatus()
    let output = OutputStore()
    let problems = ProblemsStore()
    let terminal = WebTerminalStore()
    var webSubscriptions=Set<AnyCancellable>()
    var webPublishTask:Task<Void,Never>?
    var webFocusContext="editor"
    var focusBeforeBar = "editor"
    var webFileIndex=[String]()
    var webIndexDirty=true
    var webSettingsDirty=true
    var webSettingsCache=[String:Any]()
    var workspaceGeneration=UUID()
    var changingWorkspace=false
    var webTreeChildren=[String:[FileItem]]()
    var webExpandedDirectories=Set<String>()
    var webLoadingDirectories=Set<String>()
    var webVariableChildren=[String:[[String:Any]]]()
    var webSelectedScope:Int?
    var webSearchQuery=""
    var webSelectedTerminal="shell"
    var webWindowDragOrigin:NSPoint?
    var webWindowDragMouse:NSPoint?
    var taskTerminalSession:String?
    var lastTerminalTaskID:String?
    var breakpointStatuses=[String:[[String:Any]]]()
    let languages = LanguageServiceManager()
    let plugins: PluginManager
    var taskService: TaskService
    var debugService: DebugService
    lazy var editor = EditorController(model:self)
    lazy var keyboard = KeyboardRouter(model:self)
    var languageTail: Task<Void,Never>?
    var currentRun: Task<Void,Never>?
    var standaloneProcess: TaskProcess?
    var startupDone = false
    private var pendingFileOpens: [[URL]] = []
    private var processingFileOpens = false
    var smokeStarted = false
    var benchmarkStarted = false
    var settingsObservation: AnyCancellable?
    var pluginObservation: AnyCancellable?
    let recoveryQueue = DispatchQueue(label:"woody.recovery",qos:.utility)
    var recoveryTimer: Task<Void,Never>?
    var originalContents: [String:Date] = [:]
    var paneDocuments: [Int:String] = [:]
    var activePane = 0
    var registeredTaskProviderIDs = Set<String>()
    var registeredAdapterIDs = Set<String>()
    var registeredLanguageServerIDs = Set<String>()
    var pluginThemeIDs = Set<String>()
    var rendererDocuments = Set<String>()
    var pluginProcesses: [String:TaskProcess] = [:]
    var recoveryRoot: URL { SettingsStore.appSupport.appendingPathComponent("Recovery") }
    var activeDocument: DocumentBuffer? { documents.first { $0.id == activeID } }
    var root: URL { workspace ?? activeDocument?.url?.deletingLastPathComponent() ?? FileManager.default.homeDirectoryForCurrentUser }
    var theme: WoodyTheme { settings.theme }

    init() {
        let base = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        taskService = TaskService(workspace:base)
        debugService = DebugService(taskService:taskService)
        let helper = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("woody-quickjs-host")
        plugins = PluginManager(helperExecutable:helper,userDirectory:SettingsStore.appSupport.appendingPathComponent("Extensions"))
        try? FileManager.default.createDirectory(at:recoveryRoot,withIntermediateDirectories:true)
        settings.onChange = { [weak self] in
            guard let self else { return }
            self.refreshPluginContributions()
            self.editor.send("configure",payload:self.settings.editorConfiguration())
            self.applyToolSettings()
        }
        settingsObservation = settings.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        pluginObservation = plugins.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        plugins.onOutput = { [weak self] plugin,text in self?.appendOutput("Extensions","[\(plugin)] \(text)") }
        plugins.onHostRequest = { [weak self] method,params in guard let self else { throw CancellationError() }; return try await self.pluginHostRequest(method,params:params) }
        plugins.onContributionsChanged = { [weak self] in self?.refreshPluginContributions() }
        plugins.onBarItemsChanged = { [weak self] in self?.scheduleWorkbenchUpdate() }
        configureTaskService()
        configureWebWorkbench()
        Task {
            await languages.setCallbacks(onDiagnostics:{ [weak self] uri,items,version in
                Task { @MainActor in
                    guard let self else { return }
                    guard let doc = self.documents.first(where:{$0.url==uri}), version == nil || version == doc.version else { return }
                    self.problems.set(items,url:uri)
                    self.editor.send("diagnostics",payload:["id":doc.id,"items":items.map(\.json),"version":version as Any? ?? NSNull()])
                }
            },onStatus:{ [weak self] kind,value in Task { @MainActor in self?.status.services[kind]=value; self?.appendOutput("Language Services","[\(kind.rawValue)] \(value)\n") } },onApplyEdit:{ [weak self] edit in guard let self else { return false }; return await self.applyWorkspaceEdit(edit) },onLog:{ [weak self] text in Task { @MainActor in self?.appendOutput("Language Services",text+"\n") } })
            if let resources = Bundle.main.resourceURL { await languages.addResourceDirectory(resources.appendingPathComponent("Tools")) }
            applyToolSettings()
            discoverPlugins()
            keyboard.start()
            let requestedFolder = pendingFileOpens.first?.first(where: \.hasDirectoryPath)
            let initialPath = Self.argument("--workspace") ?? Self.argument("--smoke-workspace")
                ?? Self.argument("--benchmark-workspace") ?? requestedFolder?.path
                ?? UserDefaults.standard.string(forKey: "Woody.lastWorkspace")
            if let initialPath, FileManager.default.fileExists(atPath: initialPath) {
                await openWorkspace(URL(fileURLWithPath: initialPath), restoring: true)
            }
            if let path = Self.argument("--file") { openFile(URL(fileURLWithPath:path)) }
            await refreshTools()
            startupDone = true
            processFileOpens()
            if editor.isReady { startSmokeIfRequested(); startBenchmarkIfRequested() }
        }
    }

    static func argument(_ name: String) -> String? { let args=ProcessInfo.processInfo.arguments; guard let index=args.firstIndex(of:name), index+1<args.count else { return nil }; return args[index+1] }
    static var isAutomated: Bool { argument("--smoke-report") != nil || argument("--benchmark-report") != nil }
    func appendOutput(_ channel: String, _ text: String) { output.append(channel,text) }
    func report(_ error: Error) { errorMessage=error.localizedDescription; appendOutput("Editor",error.localizedDescription+"\n") }
    func chooseWorkspace() { let panel=NSOpenPanel(); panel.canChooseDirectories=true; panel.canChooseFiles=false; panel.prompt="Open Folder"; if panel.runModal() == .OK,let url=panel.url { Task { await openWorkspace(url) } } }
    func chooseFile() { let panel=NSOpenPanel(); panel.allowsMultipleSelection=true; if panel.runModal() == .OK { panel.urls.forEach { openFile($0) } } }

    func openFromSystem(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        pendingFileOpens.append(urls)
        processFileOpens()
    }

    private func processFileOpens() {
        guard startupDone, !processingFileOpens, !pendingFileOpens.isEmpty else { return }
        processingFileOpens = true
        Task {
            defer { processingFileOpens = false }
            requests: while !pendingFileOpens.isEmpty {
                let urls = pendingFileOpens.removeFirst()
                for folder in urls where folder.hasDirectoryPath {
                    await openWorkspace(folder)
                    // The user can cancel a workspace switch in the save dialog.
                    guard workspace == folder.resolvingSymlinksInPath() else { continue requests }
                }
                for file in urls where !file.hasDirectoryPath { openFile(file) }
            }
        }
    }

    func openWorkspace(_ requestedURL: URL, restoring: Bool = false) async {
        let url = requestedURL.resolvingSymlinksInPath()
        if workspace == url { return }
        if !restoring, !(await canCloseWorkspace()) { return }
        changingWorkspace=true
        defer{changingWorkspace=false;scheduleWorkbenchUpdate()}
        panelVisible=false;panelTab="Build"
        workspaceGeneration=UUID()
        currentRun?.cancel();taskService.cancel();standaloneProcess?.cancel()
        for process in pluginProcesses.values{process.cancel()};pluginProcesses.removeAll()
        await debugService.stop();await currentRun?.value;currentRun=nil;standaloneProcess=nil
        await terminal.resetWorkspace();await languages.shutdown();await plugins.shutdown()
        status.services.removeAll();status.detail=""
        webTreeChildren.removeAll();webExpandedDirectories.removeAll();webLoadingDirectories.removeAll();webVariableChildren.removeAll();webIndexDirty=true;webSettingsDirty=true;webSelectedTerminal="shell";taskTerminalSession=nil;lastTerminalTaskID=nil;breakpointStatuses.removeAll()
        taskRunning=false;taskState="Ready";debugState = .inactive;stackFrames=[];debugScopes=[];debugVariables=[];selectedFrame=nil;webSelectedScope=nil
        for doc in documents { editor.send("close",payload:["id":doc.id]) }
        documents=[]; activeID=nil; paneDocuments=[:]
        workspace=url; settings.reload(workspace:workspace)
        if !Self.isAutomated {UserDefaults.standard.set(url.path,forKey:"Woody.lastWorkspace")}
        taskService=TaskService(workspace:url); debugService=DebugService(taskService:taskService); configureTaskService()
        refreshFiles(); refreshTasks(); discoverPlugins(); refreshSerialPorts()
        if tasks.contains(where:{$0.id.hasPrefix("esp.")}) {refreshIDFTargets()}
        let key="Woody.tabs."+root.path
        let saved=Self.isAutomated ? []:UserDefaults.standard.stringArray(forKey:key) ?? []
        for path in saved.prefix(50) where FileManager.default.fileExists(atPath:path) { openFile(URL(fileURLWithPath:path),focus:false) }
        restoreRecovery(in:url)
        if documents.isEmpty {
            let candidates=["README.md","main.swift","main.cpp","main.c","main.py","main.go","src/main.ts"]
            if let path=candidates.first(where:{FileManager.default.fileExists(atPath:url.appendingPathComponent($0).path)}) { openFile(url.appendingPathComponent(path)) }
        } else if let last=documents.last { activate(last) }
        await refreshTools()
    }

    func refreshFiles() {
        guard let workspace else { return }
        let generation=workspaceGeneration
        Task { let items=await Task.detached(priority:.userInitiated){FileItem.children(workspace)}.value;guard workspaceGeneration==generation else{return};rootItems=items }
        Task { let files=await Task.detached(priority:.utility){FileItem.files(workspace)}.value;guard workspaceGeneration==generation else{return};fileIndex=files }
    }
    func newFile() { let doc=DocumentBuffer(); documents.append(doc); activate(doc); persistSession() }

    func reorderDocument(_ id: String, before nextID: String?) {
        guard let source = documents.firstIndex(where: { $0.id == id }) else { return }

        let destination: Int
        if let nextID {
            guard let next = documents.firstIndex(where: { $0.id == nextID }), next != source else { return }
            destination = source < next ? next - 1 : next
        } else {
            destination = documents.count - 1
        }
        guard source != destination else { return }

        var reordered = documents
        let moved = reordered.remove(at: source)
        reordered.insert(moved, at: destination)
        documents = reordered
        persistSession()
    }

    func openFile(_ url: URL, focus: Bool = true, position: LSPPosition? = nil, full: Bool = false) {
        var directory: ObjCBool=false
        if FileManager.default.fileExists(atPath:url.path,isDirectory:&directory),directory.boolValue { Task { await openWorkspace(url) }; return }
        let actual=url.resolvingSymlinksInPath()
        if let existing=documents.first(where:{$0.url==actual}) { if focus { activate(existing,position:position) }; return }
        do {
            let doc=try focus ? DocumentBuffer.open(actual,full:full):DocumentBuffer.reference(actual)
            if let metadata=plugins.contributions("languages").first(where:{item in
                let extensions=item["extensions"] as? [String] ?? []
                return extensions.contains("."+actual.pathExtension) || extensions.contains(actual.pathExtension) || (item["filenames"] as? [String] ?? []).contains(actual.lastPathComponent)
            }),let language=metadata["id"] as? String {doc.language=language}
            documents.append(doc)
            originalContents[doc.id]=(try? actual.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? Date()
            if focus { activate(doc,position:position) }
            persistSession(); writeRecovery(doc)
        } catch { report(error) }
    }
    func activate(_ doc: DocumentBuffer, position: LSPPosition? = nil) {
        do { try doc.ensureLoaded() } catch { report(error); return }
        activeID=doc.id; paneDocuments[activePane]=doc.id
        status.language=doc.language; status.detail=doc.isRangePreview ? "Read-only · first 4 MiB" : doc.isLarge ? "Lightweight mode" : ""
        var payload:[String:Any]=["id":doc.id,"uri":doc.url?.absoluteString ?? "untitled:\(doc.id)","version":doc.version,"savedVersion":doc.savedVersion,"language":doc.language,"pane":activePane,"readOnly":doc.isRangePreview,"large":doc.isLarge]
        if !rendererDocuments.contains(doc.id) { payload["text"]=doc.text;rendererDocuments.insert(doc.id) }
        editor.send("open",payload:payload)
        if let records=breakpointStatuses[doc.url?.path ?? ""] {editor.send("breakpoints",payload:["id":doc.id,"breakpoints":records])}
        else {editor.send("breakpoints",payload:["id":doc.id,"lines":breakpoints[doc.url?.path ?? ""] ?? []])}
        if let position { editor.send("reveal",payload:["id":doc.id,"position":position.json]) }
        connectLanguage(doc); refreshTasks()
        if let workspace { Task { await plugins.activateForLanguage(doc.language,workspace:workspace) } }
    }
    func languageServiceKind(_ language: String) -> LanguageServerKind? {
        if plugins.contributions("languageServers").contains(where: { ($0["languageIds"] as? [String])?.contains(language) == true }) { return .custom }
        return LanguageServerKind.forLanguage(language)
    }
    func connectLanguage(_ doc: DocumentBuffer) {
        guard let url=doc.url,!doc.isRangePreview,!doc.isLarge else { return }
        let text=doc.text, version=doc.version, language=doc.language, root=root
        let previous=languageTail
        languageTail=Task { [weak self] in
            await previous?.value
            guard let self else { return }
            do { try await preparePluginLanguage(language); try await languages.openDocument(uri:url,languageID:language,text:text,version:version,workspaceRoot:root,snapshotProvider:{ [weak self,weak doc] in
                try await MainActor.run { guard let doc,self != nil else { throw CancellationError() }; return LSPDocumentSnapshot(text:doc.text,version:doc.version) }
            }) } catch { if let kind = languageServiceKind(language) { status.services[kind] = error.localizedDescription }; appendOutput("Language Services",error.localizedDescription+"\n") }
        }
    }
    func editorDidBecomeReady() {
        rendererDocuments.removeAll();activePane=0;splitCount=1
        webIndexDirty=true
        editor.send("configure",payload:settings.editorConfiguration())
        editor.send("workbench",payload:workbenchSnapshot())
        for (channel,text) in output.snapshots {editor.send("workbenchOutput",payload:["channel":channel,"text":text])}
        terminal.replay()
        if let doc=activeDocument { activate(doc) }
        if startupDone { startSmokeIfRequested(); startBenchmarkIfRequested() }
    }
    func applyEditorChanges(_ payload: [String:Any]) {
        guard let id=payload["id"] as? String,let doc=documents.first(where:{$0.id==id}),let transactions=payload["transactions"] as? [[String:Any]] else { return }
        let wasDirty=doc.isDirty
        do {
            for transaction in transactions {
                guard let base=transaction["baseVersion"] as? Int,let version=transaction["version"] as? Int,let raw=transaction["changes"] as? [[String:Any]] else { continue }
                let changes=raw.compactMap { item -> BufferChange? in guard let from=item["from"] as? Int,let to=item["to"] as? Int,let insert=item["insert"] as? String else { return nil }; return BufferChange(from:from,to:to,insert:insert) }
                try doc.apply(changes,baseVersion:base,newVersion:version)
                if let uri=doc.url,!doc.isLarge {
                    let contentChanges=raw.reversed().map { LSPContentChange(range:LSPRange($0["range"]),text:$0["insert"] as? String ?? "") }
                    let previous=languageTail
                    languageTail=Task { [weak self] in await previous?.value; do { try await self?.languages.changeDocument(uri:uri,version:version,changes:contentChanges) } catch { self?.appendOutput("Language Services",error.localizedDescription+"\n") } }
                }
            }
            editor.send("ack",payload:["id":id,"version":doc.version])
            if let uri=doc.url,problems.items.contains(where:{$0.url==uri && $0.source != "Build"}) {
                problems.set([],url:uri)
                editor.send("diagnostics",payload:["id":id,"items":[],"version":doc.version])
            }
            if doc.isDirty != wasDirty { objectWillChange.send() }
            plugins.documentChanged(["uri":doc.url?.absoluteString ?? "untitled:\(id)","version":doc.version,"documentId":id])
            scheduleRecovery(doc)
            if settings.values["files.autoSave"] as? String == "afterDelay" { scheduleAutoSave(doc) }
        } catch { report(error) }
    }

    func save(_ doc: DocumentBuffer? = nil, saveAs: Bool = false) async throws {
        guard let doc=doc ?? activeDocument else { return }
        try await editor.flush()
        var destination=doc.url
        if destination==nil || saveAs {
            let panel=NSSavePanel(); panel.nameFieldStringValue=doc.url?.lastPathComponent ?? "Untitled.txt"; panel.directoryURL=doc.url?.deletingLastPathComponent() ?? workspace
            guard panel.runModal() == .OK,let selected=panel.url else { throw CancellationError() }; destination=selected
        }
        if let destination,let expected=originalContents[doc.id],let actual=try? destination.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate,actual>expected,doc.isDirty {
            let alert=NSAlert(); alert.messageText="The file changed on disk"; alert.informativeText="Saving will replace the external changes in \(destination.lastPathComponent)."; alert.addButton(withTitle:"Save My Changes"); alert.addButton(withTitle:"Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { throw CancellationError() }
        }
        let old=doc.url
        try doc.save(to:destination)
        if let url=doc.url { originalContents[doc.id]=(try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? Date() }
        objectWillChange.send(); editor.send("saved",payload:["id":doc.id,"version":doc.savedVersion]); clearRecovery(doc); persistSession()
        if old != doc.url { if let old { await languages.closeDocument(uri:old) }; activate(doc) }
        else if let url=doc.url { try? await languages.saveDocument(uri:url) }
        if doc.url?.pathExtension=="json" { settings.reload(); refreshTasks(); refreshPluginContributions() }
    }
    func saveAll() async throws { try await editor.flush(); for doc in documents where doc.isDirty { try await save(doc) } }
    func close(_ doc: DocumentBuffer) async {
        if doc.isDirty {
            let alert=NSAlert(); alert.messageText="Save changes to \(doc.title)?"; alert.addButton(withTitle:"Save"); alert.addButton(withTitle:"Don't Save"); alert.addButton(withTitle:"Cancel")
            let answer=alert.runModal(); if answer == .alertThirdButtonReturn { return }; if answer == .alertFirstButtonReturn { do { try await save(doc) } catch { report(error); return } }
        }
        if let url=doc.url { await languages.closeDocument(uri:url) }
        editor.send("close",payload:["id":doc.id]); documents.removeAll{$0.id==doc.id}; clearRecovery(doc)
        if activeID == doc.id {
            activeID = nil
            if let next = documents.last { activate(next) } else { status.detail = "" }
        }
        persistSession()
    }
    func canCloseWorkspace() async -> Bool {
        if documents.allSatisfy({!$0.isDirty}) { return true }
        let alert=NSAlert(); alert.messageText="Save changes before opening another folder?"; alert.addButton(withTitle:"Save All"); alert.addButton(withTitle:"Don't Save"); alert.addButton(withTitle:"Cancel")
        let result=alert.runModal(); if result == .alertThirdButtonReturn { return false }
        if result == .alertFirstButtonReturn { do { try await saveAll() } catch { report(error); return false } }
        else {recoveryTimer?.cancel();for doc in documents where doc.isDirty {clearRecovery(doc)}}
        return true
    }
    func persistSession() { if !Self.isAutomated,let workspace { UserDefaults.standard.set(documents.compactMap{$0.url?.path},forKey:"Woody.tabs."+workspace.path) } }
    func writeRecovery(_ doc: DocumentBuffer) {
        guard doc.isDirty else { return }
        let record:[String:Any]=["id":doc.id,"url":doc.url?.path as Any? ?? NSNull(),"workspace":workspace?.path ?? "","text":doc.text,"savedVersion":doc.savedVersion,"version":doc.version,"updatedAt":Date().timeIntervalSince1970]
        let path=recoveryRoot.appendingPathComponent(doc.id+".json")
        recoveryQueue.async { if let data=try? JSONSerialization.data(withJSONObject:record) { try? data.write(to:path,options:.atomic) } }
    }
    func scheduleRecovery(_ doc: DocumentBuffer) { recoveryTimer?.cancel(); recoveryTimer=Task { try? await Task.sleep(nanoseconds:750_000_000); guard !Task.isCancelled else { return }; for doc in documents where doc.isDirty { writeRecovery(doc) } } }
    func clearRecovery(_ doc: DocumentBuffer) { let file=recoveryRoot.appendingPathComponent(doc.id+".json"); recoveryQueue.async { try? FileManager.default.removeItem(at:file) } }
    func restoreRecovery(in workspace: URL) {
        for file in (try? FileManager.default.contentsOfDirectory(at:recoveryRoot,includingPropertiesForKeys:nil)) ?? [] where file.pathExtension=="json" {
            guard let data=try? Data(contentsOf:file),let record=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],record["workspace"] as? String==workspace.path,let text=record["text"] as? String else { continue }
            let url=(record["url"] as? String).map{URL(fileURLWithPath:$0)}
            if let existing=documents.first(where:{$0.url==url}),existing.text==text { continue }
            if let existing=documents.first(where:{$0.url==url}) { documents.removeAll{$0.id==existing.id}; editor.send("close",payload:["id":existing.id]) }
            let doc=DocumentBuffer(url:url,text:text,id:record["id"] as? String ?? UUID().uuidString)
            try? doc.apply([BufferChange(from:0,to:0,insert:"")],baseVersion:1,newVersion:2)
            documents.append(doc); status.detail="Recovered unsaved changes"; appendOutput("Editor","Recovered \(doc.title) from \(file.lastPathComponent)\n")
        }
    }
    func scheduleAutoSave(_ doc: DocumentBuffer) { Task { try? await Task.sleep(nanoseconds:1_000_000_000); if doc.isDirty,doc.url != nil { try? await save(doc) } } }
    func search(_ query: String) {
        guard !query.isEmpty else { searchResults=[]; return }
        searching=true; let urls=fileIndex
        Task { let hits=await Task.detached(priority:.userInitiated){ () -> [SearchHit] in
            var results:[SearchHit]=[]
            for url in urls {
                guard ((try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)<2*1024*1024,let text=try? String(contentsOf:url,encoding:.utf8) else { continue }
                for (index,line) in text.components(separatedBy:"\n").enumerated() where line.localizedCaseInsensitiveContains(query) { results.append(SearchHit(url:url,line:index+1,text:String(line.prefix(300)))); if results.count>=2000 { return results } }
            }; return results
        }.value; searchResults=hits; searching=false }
    }
}

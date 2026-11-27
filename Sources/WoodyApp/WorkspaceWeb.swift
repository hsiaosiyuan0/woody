import AppKit
import Combine
import WoodyCore

/// The native host sends metadata and bounded output deltas. Source text stays
/// in the existing incremental editor bridge, independently of workbench chrome.
extension WorkspaceModel {
    func configureWebWorkbench() {
        objectWillChange.sink { [weak self] _ in self?.scheduleWorkbenchUpdate() }.store(in:&webSubscriptions)
        for publisher in [status.objectWillChange.eraseToAnyPublisher(),problems.objectWillChange.eraseToAnyPublisher(),output.objectWillChange.eraseToAnyPublisher()] {
            publisher.sink { [weak self] _ in self?.scheduleWorkbenchUpdate() }.store(in:&webSubscriptions)
        }
        for publisher in [settings.objectWillChange.eraseToAnyPublisher(),plugins.objectWillChange.eraseToAnyPublisher()] {
            publisher.sink { [weak self] _ in self?.webSettingsDirty=true;self?.scheduleWorkbenchUpdate() }.store(in:&webSubscriptions)
        }
        $fileIndex.sink { [weak self] urls in
            self?.webFileIndex=urls.map(\.path);self?.webIndexDirty=true;self?.scheduleWorkbenchUpdate()
        }.store(in:&webSubscriptions)
        $rootItems.sink { [weak self] _ in self?.webTreeChildren.removeAll();self?.scheduleWorkbenchUpdate() }.store(in:&webSubscriptions)
        output.onBatch={ [weak self] channel,text in self?.editor.send("workbenchOutput",payload:["channel":channel,"append":text]) }
        output.onClear={ [weak self] channel in self?.editor.send("workbenchOutput",payload:["channel":channel,"text":""]) }
        terminal.onData={ [weak self] session,data in self?.editor.send("terminalData",payload:["session":session,"data":data]) }
        terminal.onChange={ [weak self] in self?.scheduleWorkbenchUpdate() }
    }
    func scheduleWorkbenchUpdate() {
        guard webPublishTask==nil else{return}
        webPublishTask=Task { [weak self] in
            try? await Task.sleep(nanoseconds:24_000_000)
            guard !Task.isCancelled,let self else{return}
            self.webPublishTask=nil
            guard self.editor.isReady else{return}
            self.editor.send("workbench",payload:self.workbenchSnapshot())
        }
    }
    var isESPWorkspace:Bool {tasks.contains{$0.id.hasPrefix("esp.")} }
    private func visibleBarItems(commands: [AppCommand]) -> [PluginBarItem] {
        let items = plugins.barItems(in: root)
        guard !items.isEmpty else { return [] }
        let context = commandContext(focus: webFocusContext == "bar" ? focusBeforeBar : webFocusContext)
        func matches(_ condition: String?) -> Bool {
            condition.map { WhenExpression.evaluate($0, context: context) } ?? true
        }
        return items.compactMap { declaration in
            guard declaration.visible, matches(declaration.when) else { return nil }
            var item = declaration
            if !item.command.isEmpty {
                guard let command = commands.first(where: { $0.id == item.command }) else { return nil }
                if item.title.isEmpty { item.title = command.title }
                item.enabled = item.enabled && matches(plugins.commands.first(where: { $0.id == item.command })?.when)
            }
            return item
        }
    }

    func workbenchSnapshot() -> [String:Any] {
        if webSettingsDirty {
            webSettingsCache=["values":settings.values,"themes":settings.themes.map{["id":$0.id,"name":$0.name]},"keybindings":webKeybindings()]
            webSettingsDirty=false
        }
        var webSettings=webSettingsCache
        webSettings["installingTool"]=installingTool ?? "";webSettings["error"]=settings.error ?? ""
        func file(_ item:FileItem)->[String:Any] {
            var value:[String:Any]=["path":item.url.path,"name":item.name,"directory":item.directory,"expanded":webExpandedDirectories.contains(item.url.path)]
            if item.directory,webExpandedDirectories.contains(item.url.path) {
                if let children=webTreeChildren[item.url.path] {value["children"]=children.map(file)}
                else {loadWebDirectory(item.url);value["children"]=[];value["loading"]=true}
            }
            return value
        }
        let commands = self.commands
        let bars: [[String: Any]] = visibleBarItems(commands: commands).map { item in
            ["id": item.key.id, "pluginID": item.key.pluginID, "location": item.key.location,
             "alignment": item.alignment, "title": item.title, "tooltip": item.tooltip,
             "icon": item.icon, "command": item.command, "enabled": item.enabled]
        }
        var state:[String:Any]=[
            "barItems": bars,
            "workspace":["path":workspace?.path ?? "","name":workspace?.lastPathComponent ?? "Woody"],
            "documents":documents.map{doc in ["id":doc.id,"title":doc.title,"path":doc.url?.path ?? "","language":doc.language,"dirty":doc.isDirty,"active":doc.id==activeID,"readOnly":doc.isRangePreview,"large":doc.isLarge,"encoding":doc.encoding,"hasBOM":doc.hasBOM,"lineEnding":doc.lineEnding] as [String:Any]},
            "activeID":activeID ?? "","files":rootItems.map(file),"sidebar":sidebar,"sidebarVisible":sidebarVisible,
            "panel":["visible":panelVisible,"tab":panelTab,"channels":output.channels.filter{$0 != "Serial" || isESPWorkspace},"terminalState":terminal.snapshot,"terminalSession":webSelectedTerminal],
            "tasks":tasks.map{["id":$0.id,"label":$0.label,"providerAction":$0.providerTask?.action ?? ""]},"selectedTask":selectedTask,"taskRunning":taskRunning,"taskState":taskState,
            "launches":launches.map{["id":$0.id,"name":$0.name]},"selectedLaunch":selectedLaunch,
            "debug":["state":debugState.rawValue,"frames":stackFrames.map{["id":$0.id,"name":$0.name,"path":$0.path ?? "","line":$0.line]},"selectedFrame":selectedFrame as Any? ?? NSNull(),"selectedScope":webSelectedScope as Any? ?? NSNull(),"scopes":debugScopes.map{["name":$0.name,"reference":$0.variablesReference]},"variables":debugVariables.map{["name":$0.name,"value":$0.value,"reference":$0.variablesReference]},"variableChildren":webVariableChildren,"breakpoints":breakpoints],
            "problems":problems.items.map{["id":$0.id,"path":$0.url.path,"line":$0.line,"column":$0.column,"message":$0.message,"severity":$0.severity,"source":$0.source]},
            "search":["query":webSearchQuery,"searching":searching,"results":searchResults.map{["path":$0.url.path,"line":$0.line,"text":$0.text]}],
            "extensions":plugins.plugins.map{plugin in ["id":plugin.id,"name":plugin.name,"version":plugin.version,"runtime":plugin.runtime,"canUninstall":plugin.directory.path.hasPrefix(plugins.userDirectory.path+"/"),"enabled":plugin.enabled,"state":plugin.state,"error":plugin.lastError ?? "","description":plugin.manifest["description"] as? String ?? "","commands":plugins.commands.filter{$0.pluginID==plugin.id}.map{["id":$0.id,"title":$0.title]}] as [String:Any]},
            "theme":theme.raw,"settingsVisible":settingsVisible,"settingsTab":settingsTab,
            "settings":webSettings,
            "tools":tools.map{["kind":$0.kind.rawValue,"title":$0.kind.title,"available":$0.available,"path":$0.executable?.path ?? "","detail":$0.detail]},
            "serial":["enabled":isESPWorkspace,"ports":serialPorts,"selectedDevice":selectedDevice,"chip":selectedChip,"targets":idfTargets,"board":boardConfiguration,"sdk":taskService.idfRoot?.path ?? ""],
            "status":["cursor":status.cursor,"language":status.language,"service":activeDocument.flatMap { doc in
                guard doc.url != nil, !doc.isLarge, !doc.isRangePreview, let kind = languageServiceKind(doc.language) else { return nil }
                return status.services[kind]
            } ?? "","detail":status.detail],
            "commands":commands.map{["id":$0.id,"title":$0.title,"category":$0.category,"shortcut":$0.shortcut]},
            "paletteVisible":paletteVisible,"quickOpen":quickOpen,"errorMessage":errorMessage ?? "","terminal":terminal.snapshot
        ]
        if webIndexDirty {state["fileIndex"]=webFileIndex;webIndexDirty=false}
        return state
    }
    func loadWebDirectory(_ url:URL) {
        guard !webLoadingDirectories.contains(url.path) else{return}
        webLoadingDirectories.insert(url.path)
        let generation=workspaceGeneration
        Task {let children=await Task.detached(priority:.utility){FileItem.children(url)}.value;guard workspaceGeneration==generation else{return};webLoadingDirectories.remove(url.path);webTreeChildren[url.path]=children;scheduleWorkbenchUpdate()}
    }
    private func webKeybindings()->[String:Any] {
        let user=settings.userDirectory.appendingPathComponent("keybindings.json"),project=root.appendingPathComponent(".woody/keybindings.json")
        let empty="{\n  \"version\": \"1\",\n  \"bindings\": []\n}"
        let userObject=(try? settings.readObject(user))?["bindings"] as? [[String:Any]] ?? []
        let projectObject=(try? settings.readObject(project))?["bindings"] as? [[String:Any]] ?? []
        let all=settings.bindings(),defaultCount=max(0,all.count-settings.pluginBindings.count-userObject.count-projectObject.count)
        let records=all.enumerated().map{index,value -> [String:Any] in var result=value;result["source"]=index<defaultCount ? "Default":index<defaultCount+settings.pluginBindings.count ? "Extension":index<all.count-userObject.count ? "Workspace":"User";return result}
        return ["user":(try? String(contentsOf:user,encoding:.utf8)) ?? empty,"workspace":(try? String(contentsOf:project,encoding:.utf8)) ?? empty,"records":records]
    }
    func setWorkbenchPanel(_ tab:String,visible:Bool=true) {
        guard tab != "Serial" || isESPWorkspace else{return}
        panelTab=tab;panelVisible=visible
        if tab=="Terminal",webSelectedTerminal=="shell" {terminal.ensureShell(directory:root)}
        else if tab != "Problems" {output.select(tab)}
        scheduleWorkbenchUpdate()
    }
    func handleWorkbenchAction(_ action:String,_ payload:[String:Any]) async {
        guard !changingWorkspace || action=="webFocus" else{return}
        do {
            switch action {
            case "command": if let id=payload["id"] as? String {execute(id,args:payload["args"])}
            case "runBarItem":
                if let item = visibleBarItems(commands: commands).first(where: {
                    $0.key.pluginID == payload["pluginID"] as? String && $0.key.location == payload["location"] as? String && $0.key.id == payload["id"] as? String
                }), item.enabled, !item.command.isEmpty { execute(item.command) }
            case "openFile": if let path=payload["path"] as? String {openFile(URL(fileURLWithPath:path),position:(payload["line"] as? Int).map{LSPPosition(line:max(0,$0-1),character:max(0,(payload["column"] as? Int ?? 1)-1))})};paletteVisible=false
            case "activateDocument": if let doc=documents.first(where:{$0.id==payload["id"] as? String}) {activate(doc)}
            case "reorderDocument": if let id = payload["id"] as? String { reorderDocument(id, before: payload["before"] as? String) }
            case "closeDocument": if let doc=documents.first(where:{$0.id==payload["id"] as? String}) {await close(doc)}
            case "selectTask": selectedTask=payload["id"] as? String ?? selectedTask
            case "selectLaunch": selectedLaunch=payload["id"] as? String ?? selectedLaunch
            case "setSidebar": if let id=payload["id"] as? String {sidebar=id};sidebarVisible=payload["visible"] as? Bool ?? true
            case "setPanel": setWorkbenchPanel(payload["tab"] as? String ?? panelTab,visible:payload["visible"] as? Bool ?? true)
            case "selectOutputChannel": output.select(payload["channel"] as? String ?? "Build")
            case "clearOutput": let channel=payload["channel"] as? String ?? panelTab;if channel=="Terminal" {terminal.clear(session:webSelectedTerminal)}else if channel=="Serial" {terminal.clear(session:"serial");output.clear(channel)}else{output.clear(channel)}
            case "revealLogs": output.revealLogs()
            case "expandDirectory": if let path=payload["path"] as? String {if payload["expanded"] as? Bool ?? true {webExpandedDirectories.insert(path);loadWebDirectory(URL(fileURLWithPath:path))}else{webExpandedDirectories.remove(path)}}
            case "search": webSearchQuery=payload["query"] as? String ?? "";search(webSearchQuery)
            case "selectFrame": if let frame=stackFrames.first(where:{$0.id==payload["id"] as? Int}){await selectFrame(frame)}
            case "selectScope":if let reference=payload["reference"] as? Int {let generation=workspaceGeneration,frame=selectedFrame;webSelectedScope=reference;let values=try await debugService.variables(reference:reference);if workspaceGeneration==generation,selectedFrame==frame,webSelectedScope==reference {debugVariables=values}}
            case "expandVariable": if let reference=payload["reference"] as? Int {webVariableChildren[String(reference)]=try await debugService.variables(reference:reference).map{["name":$0.name,"value":$0.value,"reference":$0.variablesReference]}}
            case "evaluate": let expression=payload["expression"] as? String ?? "";let result=try await debugService.evaluate(expression,frameID:selectedFrame,context:"repl");appendOutput("Debug Console","> \(expression)\n\(result.result)\n")
            case "toggleBreakpoint": if let path=payload["path"] as? String,let line=payload["line"] as? Int {toggleBreakpoint(path:path,line:line)}
            case "extension": try await handleWebExtension(payload)
            case "setting": if let key=payload["key"] as? String,let value=payload["value"] {settings.set(key,value:value)}
            case "settingsPath": chooseWebSettingsPath(payload)
            case "keybindings.save": try saveWebKeybindings(payload)
            case "tool.install": if let kind=LanguageServerKind(rawValue:payload["kind"] as? String ?? ""){installTool(kind)}
            case "tool.choose": chooseWebTool(payload)
            case "selectDevice": selectedDevice=(payload["path"] ?? payload["id"]) as? String ?? ""
            case "selectChip": selectedChip=payload["id"] as? String ?? ""
            case "setBoard": boardConfiguration=payload["value"] as? String ?? "";settings.set("idf.board",value:boardConfiguration)
            case "fileAction": try await handleWebFileAction(payload)
            case "documentAction": try await handleWebDocumentAction(payload)
            case "closePalette": paletteVisible=false;editor.send("focus")
            case "closeSettings": settingsVisible=false;editor.send("focus")
            case "setSettingsTab":
                if let tab = payload["tab"] as? String, ["editor", "appearance", "keybindings", "tools", "extensions"].contains(tab) {
                    settingsTab = tab
                    if tab == "tools" { await refreshTools() }
                }
            case "dismissError": errorMessage=nil
            case "webFocus":
                let next = payload["context"] as? String ?? "chrome"
                if next == "bar", webFocusContext != "bar" { focusBeforeBar = webFocusContext }
                webFocusContext = next
            case "terminalFocus": webFocusContext="terminal"
            case "terminal.open":let session=payload["session"] as? String ?? "shell";if session=="shell"{terminal.ensureShell(directory:root)}
            case "terminal.select":let session=payload["session"] as? String ?? "shell";if session != "serial"{webSelectedTerminal=session;terminal.select(session)};setWorkbenchPanel(session=="serial" ? "Serial":"Terminal");if session=="shell" {terminal.ensureShell(directory:root)}
            case "terminal.focus": webFocusContext=payload["focused"] as? Bool == true ? "terminal":"chrome";if let session=payload["session"] as? String,session != "serial" {webSelectedTerminal=session}
            case "terminal.input": if payload["binary"] as? Bool==true,let data=Data(base64Encoded:payload["data"] as? String ?? "") {terminal.input(data,session:payload["session"] as? String ?? "shell")}else{routeWebTerminalInput(payload["data"] as? String ?? "",session:payload["session"] as? String ?? "shell")}
            case "terminal.resize": routeWebTerminalResize(columns:payload["columns"] as? Int ?? 80,rows:payload["rows"] as? Int ?? 24,session:payload["session"] as? String ?? "shell")
            case "terminal.restart":
                let session=payload["session"] as? String ?? webSelectedTerminal
                if session=="shell" {await terminal.restartShell(directory:root)}
                else if session=="debug" {await debugService.stop();startDebug()}
                else if session=="run" {standaloneProcess?.cancel();await currentRun?.value;runProgram()}
                else {taskService.cancel();await currentRun?.value;if let id=lastTerminalTaskID{runTask(id)}}
            case "terminal.clear":terminal.clear(session:payload["session"] as? String ?? webSelectedTerminal)
            case "terminal.copy": setClipboard(payload["text"] as? String ?? "")
            case "terminal.paste": editor.send("terminalPaste",payload:["session":payload["session"] as? String ?? "shell","text":NSPasteboard.general.string(forType:.string) ?? ""])
            case "window.dragStart": if let window=editor.webView.window {webWindowDragOrigin=window.frame.origin;webWindowDragMouse=NSPoint(x:payload["screenX"] as? Double ?? 0,y:payload["screenY"] as? Double ?? 0)}
            case "window.dragMove": if let origin=webWindowDragOrigin,let mouse=webWindowDragMouse,let window=editor.webView.window {window.setFrameOrigin(NSPoint(x:origin.x+(payload["screenX"] as? Double ?? mouse.x)-mouse.x,y:origin.y-((payload["screenY"] as? Double ?? mouse.y)-mouse.y)))}
            case "window.dragEnd": webWindowDragOrigin=nil;webWindowDragMouse=nil
            case "window.zoom": editor.webView.window?.performZoom(nil)
            case "refreshSerialPorts":refreshSerialPorts()
            case "setESPTarget":setESPTarget()
            case "focusEditor":editor.send("focus")
            case "copyText":setClipboard(payload["text"] as? String ?? "")
            case "refreshWorkspace":refreshFiles();refreshTasks()
            case "openSettingsJSON":openConfiguration(settings.userDirectory.appendingPathComponent("settings.json"),template:settings.values)
            case "createTheme":try createWebTheme()
            case "editTheme":editWebTheme()
            case "debugger.install":installWebDebugger(payload["kind"] as? String ?? "")
            default: break
            }
        }catch{report(error)}
        scheduleWorkbenchUpdate()
    }
    private func setClipboard(_ text:String){NSPasteboard.general.clearContents();NSPasteboard.general.setString(text,forType:.string)}
    private func handleWebExtension(_ p:[String:Any]) async throws {
        guard let id=p["id"] as? String else {if p["op"] as? String=="install" {installPlugin()};return}
        switch p["op"] as? String {
        case "enable":await plugins.setEnabled(true,id:id)
        case "disable":await plugins.setEnabled(false,id:id)
        case "uninstall":try await plugins.uninstall(id:id)
        case "activate":try await plugins.activate(id:id,workspace:root)
        case "reveal":if let plugin=plugins.plugins.first(where:{$0.id==id}) {NSWorkspace.shared.activateFileViewerSelecting([plugin.directory])}
        case "command":_ = try await plugins.execute(command:p["command"] as? String ?? id,workspace:root)
        default:break
        }
    }
    private func chooseWebTool(_ p:[String:Any]) {
        guard let kind=LanguageServerKind(rawValue:p["kind"] as? String ?? "") else{return}
        let panel=NSOpenPanel();if panel.runModal() == .OK,let url=panel.url {let key=kind == .sourcekit ? "sourcekit-lsp":kind.rawValue;settings.set("languageServers.\(key).path",value:url.path)}
    }
    private func chooseWebSettingsPath(_ p:[String:Any]) {guard let key=p["key"] as? String else{return};let panel=NSOpenPanel();panel.canChooseDirectories=p["directory"] as? Bool ?? false;panel.canChooseFiles = !panel.canChooseDirectories;if panel.runModal() == .OK,let url=panel.url{settings.set(key,value:url.path)}}
    private func createWebTheme() throws {
        let panel=NSSavePanel();panel.allowedContentTypes=[.json];panel.nameFieldStringValue="My Theme.json";panel.directoryURL=settings.userDirectory.appendingPathComponent("themes")
        guard panel.runModal() == .OK,let url=panel.url else{return}
        var value=theme.raw;value["id"]="user.theme."+UUID().uuidString.lowercased();value["name"]=url.deletingPathExtension().lastPathComponent
        try JSONSerialization.data(withJSONObject:value,options:[.prettyPrinted,.sortedKeys]).write(to:url,options:.atomic);try settings.importTheme(url);settingsVisible=false;openFile(url)
    }
    private func editWebTheme() {
        let url=settings.userDirectory.appendingPathComponent("themes/\(theme.id).json")
        do {if !FileManager.default.fileExists(atPath:url.path){try JSONSerialization.data(withJSONObject:theme.raw,options:[.prettyPrinted,.sortedKeys]).write(to:url,options:.atomic)};settingsVisible=false;openFile(url)}catch{report(error)}
    }
    private func installWebDebugger(_ kind:String) {
        guard installingTool==nil else{return};installingTool=kind
        Task {do {let path=try await DebugToolInstaller.install(kind,onLog:{[weak self] text in Task{@MainActor in self?.appendOutput("Language Services",text)}});if kind=="python"{taskService.toolPaths["debugpy-python"]=path.path}else if kind=="go"{taskService.toolPaths["dlv"]=path.path};status.detail="Debugger installed"}catch{report(error)};installingTool=nil;scheduleWorkbenchUpdate()}
    }
    private func saveWebKeybindings(_ p:[String:Any]) throws {
        let text=p["json"] as? String ?? ""
        guard let data=text.data(using:.utf8),let object=try JSONSerialization.jsonObject(with:data) as? [String:Any],object["version"] as? String=="1",let bindings=object["bindings"] as? [[String:Any]],bindings.allSatisfy({$0["key"] is String && $0["command"] is String}) else {throw webError("Use version \"1\" and a bindings array containing key and command.")}
        let url=p["scope"] as? String=="workspace" ? root.appendingPathComponent(".woody/keybindings.json"):settings.userDirectory.appendingPathComponent("keybindings.json")
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true);try data.write(to:url,options:.atomic);settings.reload();status.detail="Keyboard shortcuts saved";if p["openInEditor"] as? Bool==true {settingsVisible=false;openFile(url)}
    }
    private func handleWebDocumentAction(_ p:[String:Any]) async throws {
        guard let doc=documents.first(where:{$0.id==p["id"] as? String}) else{return}
        switch p["op"] as? String {
        case "save":try await save(doc)
        case "saveAs":try await save(doc,saveAs:true)
        case "copyPath":setClipboard(doc.url?.path ?? doc.title)
        case "reveal":if let url=doc.url{NSWorkspace.shared.activateFileViewerSelecting([url])}
        case "closeOthers":for other in documents where other.id != doc.id {await close(other)}
        case "closeAll":for other in documents {await close(other)}
        case "close":await close(doc)
        default:break
        }
    }
    private func handleWebFileAction(_ p:[String:Any]) async throws {
        guard let path=p["path"] as? String else{return};let url=URL(fileURLWithPath:path)
        switch p["op"] as? String {
        case "open":openFile(url)
        case "openToSide":editor.send("split");activePane=1;openFile(url)
        case "reveal":NSWorkspace.shared.activateFileViewerSelecting([url])
        case "copyPath":setClipboard(path)
        case "newFile","newFolder","rename":
            guard let name=p["name"] as? String,!name.isEmpty,name != ".",name != "..",(name as NSString).lastPathComponent==name else {throw webError("Enter a file or folder name.")}
            let op=p["op"] as? String ?? "",target=(op=="rename" ? url.deletingLastPathComponent():url).appendingPathComponent(name)
            guard !FileManager.default.fileExists(atPath:target.path) else {throw webError("A file with that name already exists.")}
            if op=="rename" {
                try FileManager.default.moveItem(at:url,to:target)
                for doc in documents {
                    guard let old=doc.url,old.path==path || old.path.hasPrefix(path+"/") else{continue}
                    await languages.closeDocument(uri:old);doc.url=URL(fileURLWithPath:target.path+String(old.path.dropFirst(path.count)));doc.language=DocumentBuffer.language(for:doc.url)
                    if doc.id==activeID {activate(doc)}
                }
                persistSession()
            }else if op=="newFolder" {try FileManager.default.createDirectory(at:target,withIntermediateDirectories:false)}
            else {try Data().write(to:target,options:.atomic);openFile(target)}
            refreshFiles()
        case "trash":try FileManager.default.trashItem(at:url,resultingItemURL:nil);refreshFiles()
        default:break
        }
    }
    private func webError(_ message:String)->NSError {NSError(domain:"Woody.Workbench",code:1,userInfo:[NSLocalizedDescriptionKey:message])}
    func toggleBreakpoint(path:String,line:Int) {
        if let doc=documents.first(where:{$0.url?.path==path}) {toggleBreakpoint(doc,line:line);return}
        var lines=breakpoints[path] ?? [];if lines.contains(line){lines.removeAll{$0==line}}else{lines.append(line)};breakpoints[path]=lines.sorted()
        if debugService.active {Task{_ = try? await debugService.setBreakpoints(path:path,lines:lines)}}
    }
}

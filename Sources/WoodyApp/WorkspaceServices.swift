import AppKit
import WoodyCore

extension WorkspaceModel {
    func configureTaskService() {
        taskService.onOutput = { [weak self] text in Task { @MainActor in guard let self else { return }; self.appendOutput(self.panelTab=="Serial" ? "Serial" : "Build",text); self.terminal.feed(text) } }
        taskService.onState = { [weak self] state in Task { @MainActor in
            guard let self else{return};self.taskState=state.displayName;self.taskRunning=state.isRunning
            if !state.isRunning {
                self.refreshFiles()
                if self.taskService.lastResult?.artifacts.contains(where:{$0.kind=="compileCommands"}) == true {
                    let previous=self.languageTail,workspace=self.root
                    self.languageTail=Task{await previous?.value;await self.languages.refreshBuildConfiguration(workspaceRoot:workspace)}
                    for doc in self.documents where self.rendererDocuments.contains(doc.id) && ["c","cpp"].contains(doc.language) {self.connectLanguage(doc)}
                }
            }
        } }
        taskService.onDiagnostic = { [weak self] item in Task { @MainActor in self?.problems.items.append(ProblemItem(url:item.url,line:item.line,column:item.column,severity:item.severity=="error" ? 1:2,message:item.message,source:"Build")) } }
        debugService.onOutput = { [weak self] text in Task { @MainActor in self?.appendOutput("Debug Console",text); self?.terminal.feed(text) } }
        debugService.onState = { [weak self] state in Task { @MainActor in
            guard let self else { return }; self.debugState=state
            if state != .stopped { self.debugVariables=[]; self.debugScopes=[]; self.stackFrames=[]; self.selectedFrame=nil; self.editor.send("execution",payload:["id":"","line":0]) }
        } }
        debugService.onEvent = { [weak self] event,body in Task { @MainActor in
            guard let self else { return }
            if event=="stopped" { await self.refreshDebugFrame() }
            if event=="breakpoint" { self.status.detail="Breakpoint updated" }
        } }
        let adapter=Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("woody-gdb-dap")
        if let adapter,FileManager.default.isExecutableFile(atPath:adapter.path) { debugService.adapterPath=adapter.path }
        applyTaskSettings()
    }
    func applyTaskSettings() {
        for name in ["cmake","ninja","swift","go","python","tsc","clang","clang++","lldb-dap","dlv","openocd","gdb"] { if let path=settings.values["tools.\(name)"] as? String,!path.isEmpty { taskService.toolPaths[name]=path } }
        if let path=settings.values["idf.path"] as? String,!path.isEmpty { taskService.idfRoot=URL(fileURLWithPath:path) }
        else {
            let home=FileManager.default.homeDirectoryForCurrentUser
            let candidates=[ProcessInfo.processInfo.environment["IDF_PATH"].map{URL(fileURLWithPath:$0)},home.appendingPathComponent("esp/esp-idf"),home.appendingPathComponent("esp-idf")].compactMap{$0}
            taskService.idfRoot=candidates.first{FileManager.default.fileExists(atPath:$0.appendingPathComponent("tools/idf.py").path)}
        }
        if let path=settings.values["python.interpreter"] as? String,!path.isEmpty { taskService.toolPaths["python"]=path }
        if let board=settings.values["idf.board"] as? String { boardConfiguration=board; debugService.boardConfiguration=board }
    }
    func applyToolSettings() {
        applyTaskSettings()
        let paths:[LanguageServerKind:String]=[.clangd:"clangd",.sourcekit:"sourcekit-lsp",.python:"pylsp",.go:"gopls",.typescript:"typescript-native"]
        Task { for (kind,name) in paths { let path=settings.values["languageServers.\(name).path"] as? String; await languages.setServerPath(path?.isEmpty==false ? path:nil,for:kind) }; if let python=settings.values["python.interpreter"] as? String { await languages.setPythonInterpreter(python.isEmpty ? nil:python) }; await refreshTools() }
    }
    func refreshTools() async {
        tools=await languages.toolStatuses(workspaceRoot:root)
        if let ts=tools.first(where:{$0.kind == .typescript})?.executable { taskService.toolPaths["tsc"]=ts.path }
    }
    func installTool(_ kind: LanguageServerKind) {
        guard installingTool==nil else { return }; installingTool=kind.rawValue
        Task {
            do { let installed=try await LanguageToolInstaller.install(kind,onLog:{ [weak self] text in Task { @MainActor in self?.appendOutput("Language Services",text) } }); appendOutput("Language Services","Installed \(installed.path)\n"); await languages.restartAll(); if let doc=activeDocument { connectLanguage(doc) } }
            catch { report(error) }
            installingTool=nil; await refreshTools()
        }
    }
    func refreshTasks() {
        do {
            var discovered=try taskService.tasks()
            for item in taskService.detectTasks(currentFile:activeDocument?.url) where !discovered.contains(where:{$0.id==item.id}) { discovered.append(item) }
            tasks=discovered
            if !tasks.contains(where:{$0.id==selectedTask}) { selectedTask=tasks.first?.id ?? "" }
            launches=try LaunchConfiguration.load(workspace:root)
            if !launches.contains(where:{$0.id==selectedLaunch}) { selectedLaunch=launches.first?.id ?? "" }
        } catch { report(error) }
    }
    func runTask(_ taskID: String? = nil) {
        let id=taskID ?? selectedTask
        guard !id.isEmpty else { status.detail="Open a buildable file or configure .woody/tasks.json"; paletteVisible=true; return }
        panelVisible=true; let task=tasks.first{$0.id==id}; panelTab=id.contains("monitor") ? "Serial" : task?.output=="pty" ? "Terminal":"Build"; output.select(panelTab)
        currentRun=Task { do { try await saveAll(); problems.items.removeAll{$0.source=="Build"}; _=try await taskService.run(taskID:id,currentFile:activeDocument?.url,device:selectedDevice.isEmpty ? nil:selectedDevice) } catch { if !(error is CancellationError) { report(error) } } }
    }
    func runProgram() {
        panelVisible=true; panelTab="Terminal"
        currentRun=Task {
            do {
                try await saveAll()
                let result=try await taskService.run(taskID:selectedTask,currentFile:activeDocument?.url,device:selectedDevice.isEmpty ? nil:selectedDevice)
                guard let executable=result.executable else { throw NSError(domain:"Woody",code:1,userInfo:[NSLocalizedDescriptionKey:"This task did not produce a runnable program. Choose a Run task for interpreted languages."]) }
                let process=TaskProcess(); standaloneProcess=process; process.onOutput={ [weak self] text in Task { @MainActor in self?.terminal.feed(text); self?.appendOutput("Run",text) } }
                let execution=try await process.run(TaskProcessSpecification(executable:executable.path,directory:root,usePTY:true))
                appendOutput("Run","\nProcess exited \(execution.exitCode)\n"); standaloneProcess=nil
            } catch { report(error) }
        }
    }
    func startDebug() {
        if debugState == .stopped { Task { do { try await debugService.continueExecution() } catch { report(error) } }; return }
        guard !debugService.active else { return }
        panelVisible=true; sidebar="debug"; output.select("Debug Console"); panelTab="Debug Console"
        currentRun=Task {
            do {
                try await saveAll(); refreshTasks()
                var configuration: LaunchConfiguration
                if let selected=launches.first(where:{$0.id==selectedLaunch}) { configuration=selected }
                else if activeDocument?.language=="python" { configuration=LaunchConfiguration(name:"Debug Current Python File",type:"woody.debugpy",program:activeDocument?.url?.path) }
                else if activeDocument?.language=="go" { configuration=LaunchConfiguration(name:"Debug Go",type:"woody.delve",preLaunchTask:selectedTask,program:"${artifact:\(selectedTask):executable}",adapterConfig:["mode":.string("exec")]) }
                else if selectedTask.hasPrefix("esp.") { configuration=LaunchConfiguration(name:"ESP32 JTAG",type:"woody.esp-gdb",request:"attach",preLaunchTask:"esp.flash",program:"${artifact:esp.build:symbols}") }
                else { configuration=LaunchConfiguration(name:"Debug with LLDB",type:"woody.lldb",preLaunchTask:selectedTask.isEmpty ? nil:selectedTask,program:selectedTask.isEmpty ? activeDocument?.url?.path:"${artifact:\(selectedTask):executable}") }
                if configuration.console==nil { configuration.console="integratedTerminal" }
                debugService.selectedDevice=selectedDevice.isEmpty ? nil:selectedDevice
                debugService.boardConfiguration=boardConfiguration.isEmpty ? nil:boardConfiguration
                try await debugService.start(configuration:configuration,workspace:root,breakpoints:breakpoints,currentFile:activeDocument?.url)
            } catch { report(error) }
        }
    }
    func toggleBreakpoint(_ doc: DocumentBuffer, line: Int) {
        guard let path=doc.url?.path else { return }
        var values=breakpoints[path] ?? []; if values.contains(line) { values.removeAll{$0==line} } else { values.append(line) }; values.sort(); breakpoints[path]=values
        editor.send("breakpoints",payload:["id":doc.id,"lines":values])
        if debugService.active { Task { do { _=try await debugService.setBreakpoints(path:path,lines:values) } catch { report(error) } } }
    }
    func refreshDebugFrame() async {
        do { stackFrames=try await debugService.stackTrace(); if let first=stackFrames.first { await selectFrame(first) } } catch { report(error) }
    }
    func selectFrame(_ frame: DebugStackFrame) async {
        selectedFrame=frame.id
        if let path=frame.path { openFile(URL(fileURLWithPath:path),position:LSPPosition(line:max(0,frame.line-1),character:max(0,frame.column-1))); if let doc=activeDocument { editor.send("execution",payload:["id":doc.id,"line":frame.line]) } }
        do { debugScopes=try await debugService.scopes(frameID:frame.id); if let first=debugScopes.first(where:{!$0.expensive}) ?? debugScopes.first { debugVariables=try await debugService.variables(reference:first.variablesReference) } } catch { report(error) }
    }
    func sendTerminalInput(_ bytes: ArraySlice<UInt8>) { let value=String(decoding:bytes,as:UTF8.self); if debugService.active { debugService.sendTerminalInput(value) } else if let standaloneProcess { standaloneProcess.sendInput(value) } else { taskService.sendInput(value) } }
    func resizeTerminal(columns: Int, rows: Int) { taskService.resizeTerminal(rows:UInt16(clamping:rows),columns:UInt16(clamping:columns)); debugService.resizeTerminal(rows:UInt16(clamping:rows),columns:UInt16(clamping:columns)) }
    func refreshSerialPorts() { serialPorts=ESPDeviceDiscovery.serialPorts(); if !serialPorts.contains(selectedDevice) { selectedDevice=serialPorts.first ?? "" } }
    func chooseIDF() { let panel=NSOpenPanel(); panel.canChooseDirectories=true; panel.canChooseFiles=false; panel.message="Select the ESP-IDF directory containing export.sh and tools/idf.py"; if panel.runModal() == .OK,let url=panel.url { settings.set("idf.path",value:url.path); refreshTasks(); refreshIDFTargets() } }
    func refreshIDFTargets() {
        guard let sdk=taskService.idfRoot else{return}
        if let config=try? String(contentsOf:root.appendingPathComponent("sdkconfig"),encoding:.utf8),let line=config.components(separatedBy:"\n").first(where:{$0.hasPrefix("CONFIG_IDF_TARGET=")}) {selectedChip=String(line.dropFirst("CONFIG_IDF_TARGET=".count)).trimmingCharacters(in:CharacterSet(charactersIn:"\""))}
        Task {do{let env=try await taskService.environmentForIDF();guard let python=try TaskService.findExecutable("python",environment:env) else{return};let result=try await TaskProcess().run(TaskProcessSpecification(executable:python,arguments:[sdk.appendingPathComponent("tools/idf.py").path,"--list-targets"],directory:root,environment:env));idfTargets=result.output.components(separatedBy:.newlines).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{$0.range(of:"^esp32[a-z0-9]*$",options:.regularExpression) != nil};if selectedChip.isEmpty{selectedChip=idfTargets.first ?? ""}}catch{appendOutput("Build",error.localizedDescription+"\n")}}
    }
    func setESPTarget() {
        guard !selectedChip.isEmpty else{return}
        let alert=NSAlert();alert.messageText="Set target to \(selectedChip)?";alert.informativeText="ESP-IDF will regenerate sdkconfig and the selected build directory. Existing sdkconfig is backed up by IDF.";alert.addButton(withTitle:"Set Target");alert.addButton(withTitle:"Cancel");guard alert.runModal() == .alertFirstButtonReturn else{return}
        panelVisible=true;panelTab="Build";output.select("Build")
        let task=WorkspaceTask(id:"esp.set-target",label:"Set ESP Target",provider:ProviderTask(providerId:"woody.esp-idf",action:"set-target",target:selectedChip))
        currentRun=Task{do{try await saveAll();_=try await taskService.run(task:task);refreshFiles();refreshTasks()}catch{report(error)}}
    }

    func handleEditorMessage(_ kind: String, payload: [String:Any]) async {
        switch kind {
        case "request":
            guard let id=payload["id"] as? String,let method=payload["method"] as? String else { return }
            do { let result=try await editorRequest(method,params:payload["params"] as? [String:Any] ?? [:]); editor.send("reply",payload:["id":id,"result":result]) }
            catch { editor.send("reply",payload:["id":id,"error":error.localizedDescription]) }
        case "summary":
            if Date().timeIntervalSince(lastCursorUpdate)>0.07 { status.cursor="Ln \(payload["line"] as? Int ?? 1), Col \(payload["column"] as? Int ?? 1)"; lastCursorUpdate=Date() }
            let from=payload["from"] as? Int ?? 0,to=payload["to"] as? Int ?? 0; status.selection=NSRange(location:from,length:max(0,to-from)); activeDocument?.selection=status.selection
        case "clean":
            if let id=payload["id"] as? String,let version=payload["version"] as? Int,let doc=documents.first(where:{$0.id==id}),doc.version==version {doc.markSaved(version:version);clearRecovery(doc);objectWillChange.send()}
        case "activePane": activePane=payload["pane"] as? Int ?? 0; if let id=payload["id"] as? String { activeID=id; status.language=activeDocument?.language ?? "plaintext" }
        case "attached": if let id=payload["id"] as? String { paneDocuments[payload["pane"] as? Int ?? 0]=id }
        case "cold": if let id=payload["id"] as? String,let doc=documents.first(where:{$0.id==id}),!doc.isDirty { rendererDocuments.remove(id); doc.unloadIfClean(); if let url=doc.url { await languages.closeDocument(uri:url) } }
        case "splitChanged": splitCount=payload["count"] as? Int ?? 1; activePane=payload["active"] as? Int ?? 0
        case "breakpoint": if let id=payload["id"] as? String,let doc=documents.first(where:{$0.id==id}),let line=payload["line"] as? Int { toggleBreakpoint(doc,line:line) }
        case "command": if let id=payload["id"] as? String { execute(id) }
        case "error": errorMessage=payload["message"] as? String; appendOutput("Editor","JavaScript: \(payload)\n")
        default: break
        }
    }
    func editorRequest(_ method: String, params: [String:Any]) async throws -> Any {
        guard let id=params["id"] as? String,let doc=documents.first(where:{$0.id==id}),let uri=doc.url else { return NSNull() }
        await languageTail?.value
        let position=LSPPosition(params["position"]) ?? LSPPosition(line:0,character:0)
        switch method {
        case "lsp.completion": return try await languages.completion(uri:uri,position:position)
        case "lsp.hover": return try await languages.hover(uri:uri,position:position)
        case "lsp.definition": return try await languages.definition(uri:uri,position:position).map(\.json)
        default: return NSNull()
        }
    }
    func cursorPosition() -> LSPPosition {
        guard let doc=activeDocument else { return LSPPosition(line:0,character:0) }
        let text=doc.text as NSString,location=min(status.selection.location,text.length)
        let prefix=text.substring(to:location) as NSString
        let lines=(prefix as String).components(separatedBy:"\n")
        return LSPPosition(line:lines.count-1,character:(lines.last! as NSString).length)
    }
    func formatDocument() async throws {
        guard let doc=activeDocument,let uri=doc.url else { return }
        try await editor.flush(); await languageTail?.value; let version=doc.version
        let edits=try await languages.format(uri:uri,tabSize:settings.values["editor.tabSize"] as? Int ?? 4)
        _=try await editor.call("applyEdits",payload:["id":doc.id,"version":version,"changes":edits.map(\.json)])
    }
    func definition() async throws {
        guard let doc=activeDocument,let uri=doc.url else { return }
        try await editor.flush(); await languageTail?.value
        let targets=try await languages.definition(uri:uri,position:cursorPosition())
        if let first=targets.first { openFile(first.uri,position:first.range.start) }
    }
    func renameSymbol() async throws {
        guard let doc=activeDocument,let uri=doc.url else { return }
        let input=NSTextField(frame:NSRect(x:0,y:0,width:300,height:24)); let alert=NSAlert(); alert.messageText="Rename Symbol"; alert.accessoryView=input; alert.addButton(withTitle:"Rename"); alert.addButton(withTitle:"Cancel"); alert.window.initialFirstResponder=input
        guard alert.runModal() == .alertFirstButtonReturn,!input.stringValue.isEmpty else { return }
        try await editor.flush(); await languageTail?.value
        let edit=try await languages.rename(uri:uri,position:cursorPosition(),newName:input.stringValue)
        guard await applyWorkspaceEdit(edit) else { throw DocumentBuffer.BufferError.versionMismatch }
    }
    func applyWorkspaceEdit(_ edit: [String:Any]) async -> Bool {
        do {
            try await editor.flush()
            var entries:[(String,Int?,[[String:Any]])]=[]
            for (uri,raw) in edit["changes"] as? [String:Any] ?? [:] { entries.append((uri,nil,raw as? [[String:Any]] ?? [])) }
            for change in edit["documentChanges"] as? [[String:Any]] ?? [] {
                guard let textDocument=change["textDocument"] as? [String:Any],let uri=textDocument["uri"] as? String else { throw NSError(domain:"Woody",code:1,userInfo:[NSLocalizedDescriptionKey:"This edit includes file operations. Review and apply those files manually."]) }
                entries.append((uri,textDocument["version"] as? Int,change["edits"] as? [[String:Any]] ?? []))
            }
            if entries.count>1 {
                let alert=NSAlert(); alert.messageText="Apply changes to \(entries.count) files?"; alert.informativeText=entries.compactMap{URL(string:$0.0)?.lastPathComponent}.joined(separator:"\n"); alert.addButton(withTitle:"Apply"); alert.addButton(withTitle:"Cancel"); if alert.runModal() != .alertFirstButtonReturn { return false }
            }
            for (raw,version,_) in entries { if let url=URL(string:raw),let doc=documents.first(where:{$0.url==url}),let version,version != doc.version { return false } }
            let previous=activeDocument
            for (raw,_,changes) in entries {
                guard let url=URL(string:raw) else { return false }; openFile(url)
                guard let doc=documents.first(where:{$0.url==url}) else { return false }
                _=try await editor.call("applyEdits",payload:["id":doc.id,"version":doc.version,"changes":changes])
            }
            if let previous { activate(previous) }; return true
        } catch { report(error); return false }
    }
}

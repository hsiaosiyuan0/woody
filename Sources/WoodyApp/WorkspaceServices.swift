import AppKit
import WoodyCore

extension WorkspaceModel {
    func configureTaskService() {
        let generation=workspaceGeneration
        taskService.onTaskOutput = { [weak self] id,text,pty in Task { @MainActor in
            guard let self,self.workspaceGeneration==generation else{return}
            let serial=id=="esp.monitor" || self.tasks.first(where:{$0.id==id})?.providerTask?.action=="monitor"
            if serial || !pty {self.appendOutput(serial ? "Serial":"Build",text)}
            if pty {
                let session=serial ? "serial":"task"
                self.lastTerminalTaskID=id
                if self.taskTerminalSession != session {self.taskTerminalSession=session;self.terminal.beginExternal(session,title:serial ? "Serial monitor":"Task",directory:self.root)}
                self.terminal.feed(text,session:session)
            }
        } }
        taskService.onState = { [weak self] state in Task { @MainActor in
            guard let self,self.workspaceGeneration==generation else{return};self.taskState=state.displayName;self.taskRunning=state.isRunning
            if !state.isRunning {
                if let session=self.taskTerminalSession {self.terminal.finishExternal(session,exitCode:self.taskService.lastResult?.exitCode);self.taskTerminalSession=nil}
                self.refreshFiles()
                if self.taskService.lastResult?.artifacts.contains(where:{$0.kind=="compileCommands"}) == true {
                    let previous=self.languageTail,workspace=self.root
                    self.languageTail=Task{await previous?.value;guard self.workspaceGeneration==generation else{return};await self.languages.refreshBuildConfiguration(workspaceRoot:workspace)}
                    for doc in self.documents where self.rendererDocuments.contains(doc.id) && ["c","cpp"].contains(doc.language) {self.connectLanguage(doc)}
                }
            }
        } }
        taskService.onDiagnostic = { [weak self] item in Task { @MainActor in guard let self,self.workspaceGeneration==generation else{return};self.problems.items.append(ProblemItem(url:item.url,line:item.line,column:item.column,severity:item.severity=="error" ? 1:2,message:item.message,source:"Build")) } }
        debugService.onOutput = { [weak self] text in Task { @MainActor in guard let self,self.workspaceGeneration==generation else{return};self.appendOutput("Debug Console",text) } }
        debugService.onTerminalStarted = { [weak self] pid in Task { @MainActor in guard let self,self.workspaceGeneration==generation else{return};self.terminal.beginExternal("debug",title:"Debug target",directory:self.root,pid:pid);self.webSelectedTerminal="debug" } }
        debugService.onTerminalOutput = { [weak self] text in Task { @MainActor in guard let self,self.workspaceGeneration==generation else{return};self.terminal.feed(text,session:"debug") } }
        debugService.onBreakpointsUpdated={ [weak self] path,requested,result in Task { @MainActor in
            guard let self,self.workspaceGeneration==generation,self.breakpoints[path]==requested else{return}
            self.breakpoints[path]=result.map(\.line).sorted()
            self.breakpointStatuses[path]=result.map{["id":$0.id,"line":$0.line,"verified":$0.verified,"pending":!$0.verified,"message":$0.message ?? ""]}
            if let doc=self.documents.first(where:{$0.url?.path==path}) {self.editor.send("breakpoints",payload:["id":doc.id,"breakpoints":self.breakpointStatuses[path] ?? []])}
        } }
        debugService.onState = { [weak self] state in Task { @MainActor in
            guard let self,self.workspaceGeneration==generation else { return }; self.debugState=state
            if state != .stopped { self.debugVariables=[]; self.debugScopes=[]; self.stackFrames=[]; self.selectedFrame=nil;self.webSelectedScope=nil; self.editor.send("execution",payload:["id":"","line":0]) }
            if state == .inactive || state == .failed {
                self.terminal.finishExternal("debug");self.breakpointStatuses.removeAll()
                for doc in self.documents {if let path=doc.url?.path {self.editor.send("breakpoints",payload:["id":doc.id,"lines":self.breakpoints[path] ?? []])}}
            }
        } }
        debugService.onEvent = { [weak self] event,body in Task { @MainActor in
            guard let self,self.workspaceGeneration==generation else { return }
            if event=="stopped" {
                await self.refreshDebugFrame()
                guard self.workspaceGeneration==generation else{return}
                if self.debugService.state == .stopped {self.confirmHitDebugBreakpoints(body)}
            }
            if event=="breakpoint" {self.applyDebugBreakpointEvent(body)}
            if event=="exited" {self.terminal.finishExternal("debug",exitCode:(body["exitCode"] as? Int).map(Int32.init))}
        } }
        let adapter=Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("woody-gdb-dap")
        if let adapter,FileManager.default.isExecutableFile(atPath:adapter.path) { debugService.adapterPath=adapter.path }
        applyTaskSettings()
        terminal.onExternalInput={ [weak self] session,data in
            guard let self,self.workspaceGeneration==generation else{return}
            if session=="debug" {self.debugService.sendTerminalInput(data)}
            else if session=="run" {self.standaloneProcess?.sendInput(data)}
            else {self.taskService.sendInput(data)}
        }
        terminal.onExternalResize={ [weak self] session,columns,rows in
            guard let self,self.workspaceGeneration==generation else{return}
            if session=="debug" {self.debugService.resizeTerminal(rows:UInt16(clamping:rows),columns:UInt16(clamping:columns))}
            else if session=="run" {self.standaloneProcess?.resize(rows:UInt16(clamping:rows),columns:UInt16(clamping:columns))}
            else {self.taskService.resizeTerminal(rows:UInt16(clamping:rows),columns:UInt16(clamping:columns))}
        }
    }
    func applyDebugBreakpointEvent(_ body:[String:Any]) {
        guard let point=body["breakpoint"] as? [String:Any] else{return}
        let sourcePath=((point["source"] as? [String:Any])?["path"] as? String).map{path in
            (path.hasPrefix("/") ? URL(fileURLWithPath:path):root.appendingPathComponent(path)).resolvingSymlinksInPath().path
        }
        // Adapters may report an alias (/tmp vs /private/tmp), or only an ID.
        // Keep the native document's canonical path while accepting that update.
        let paths=sourcePath.flatMap{breakpointStatuses[$0] == nil ? nil:[$0]} ?? breakpointStatuses.keys.sorted()
        for path in paths {
            guard var records=breakpointStatuses[path],let index=records.firstIndex(where:{record in
                if let id=point["id"] as? Int{return record["id"] as? Int==id}
                return sourcePath==path && record["line"] as? Int==point["line"] as? Int
            }) else{continue}
            let oldLine=records[index]["line"] as? Int ?? 1
            let line=point["line"] as? Int ?? oldLine
            let verified=body["reason"] as? String != "removed" && point["verified"] as? Bool==true
            records[index]["line"]=line;records[index]["verified"]=verified;records[index]["pending"] = !verified
            records[index]["message"]=point["message"] as? String ?? ""
            breakpointStatuses[path]=records
            if line != oldLine {breakpoints[path]=Array(Set((breakpoints[path] ?? []).map{$0==oldLine ? line:$0})).sorted()}
            if let doc=documents.first(where:{$0.url?.path==path}) {editor.send("breakpoints",payload:["id":doc.id,"breakpoints":records])}
            break
        }
    }
    func confirmHitDebugBreakpoints(_ body:[String:Any]) {
        guard body["reason"] as? String=="breakpoint",let hits=body["hitBreakpointIds"] as? [Int],!hits.isEmpty else{return}
        // A stopped event names the breakpoint that actually fired. LLDB may
        // have sent an unresolved address update while loading the executable.
        for path in Array(breakpointStatuses.keys) {
            guard var records=breakpointStatuses[path] else{continue}
            var changed=false
            for index in records.indices where hits.contains(records[index]["id"] as? Int ?? -1) {
                records[index]["verified"]=true;records[index]["pending"]=false;records[index]["message"]="";changed=true
            }
            if changed {
                breakpointStatuses[path]=records
                if let doc=documents.first(where:{$0.url?.path==path}) {editor.send("breakpoints",payload:["id":doc.id,"breakpoints":records])}
            }
        }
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
        let task=tasks.first{$0.id==id},serial=id=="esp.monitor" || tasks.first(where:{$0.id==id})?.providerTask?.action=="monitor"
        let pty=task?.output=="pty" || ["menuconfig","monitor"].contains(task?.providerTask?.action ?? "")
        taskTerminalSession=nil
        if serial || pty {let session=serial ? "serial":"task";if !serial{webSelectedTerminal=session};terminal.beginExternal(session,title:task?.label ?? id,directory:root);taskTerminalSession=session;lastTerminalTaskID=id}
        setWorkbenchPanel(serial ? "Serial":pty ? "Terminal":"Build")
        let generation=workspaceGeneration,service=taskService
        currentRun=Task { do { try await saveAll();try Task.checkCancellation();problems.items.removeAll{$0.source=="Build"}; _=try await service.run(taskID:id,currentFile:activeDocument?.url,device:selectedDevice.isEmpty ? nil:selectedDevice) } catch { if workspaceGeneration==generation,!(error is CancellationError) { report(error) } } }
    }
    func runProgram() {
        webSelectedTerminal="run";setWorkbenchPanel("Terminal")
        let generation=workspaceGeneration,service=taskService
        currentRun=Task {
            do {
                try await saveAll();try Task.checkCancellation()
                let result=try await service.run(taskID:selectedTask,currentFile:activeDocument?.url,device:selectedDevice.isEmpty ? nil:selectedDevice)
                try Task.checkCancellation()
                guard let executable=result.executable else { throw NSError(domain:"Woody",code:1,userInfo:[NSLocalizedDescriptionKey:"This task did not produce a runnable program. Choose a Run task for interpreted languages."]) }
                let process=TaskProcess(); standaloneProcess=process;terminal.beginExternal("run",title:executable.lastPathComponent,directory:root)
                process.onOutput={ [weak self] text in Task { @MainActor in guard let self,self.workspaceGeneration==generation else{return};self.terminal.feed(text,session:"run") } }
                let execution=try await process.run(TaskProcessSpecification(executable:executable.path,directory:root,usePTY:true))
                guard workspaceGeneration==generation else{return}
                terminal.feed("\r\nProcess exited \(execution.exitCode)\r\n",session:"run");terminal.finishExternal("run",exitCode:execution.exitCode);standaloneProcess=nil
            } catch {if workspaceGeneration==generation,!(error is CancellationError){report(error)}}
        }
    }
    func startDebug() {
        if debugState == .stopped { Task { do { try await debugService.continueExecution() } catch { report(error) } }; return }
        guard !debugService.active else { return }
        panelVisible=true; sidebar="debug"; output.select("Debug Console"); panelTab="Debug Console"
        let generation=workspaceGeneration,service=debugService
        currentRun=Task {
            do {
                try await saveAll();try Task.checkCancellation();refreshTasks()
                var configuration: LaunchConfiguration
                if let selected=launches.first(where:{$0.id==selectedLaunch}) { configuration=selected }
                else if activeDocument?.language=="python" { configuration=LaunchConfiguration(name:"Debug Current Python File",type:"woody.debugpy",program:activeDocument?.url?.path) }
                else if activeDocument?.language=="go" { configuration=LaunchConfiguration(name:"Debug Go",type:"woody.delve",preLaunchTask:selectedTask,program:"${artifact:\(selectedTask):executable}",adapterConfig:["mode":.string("exec")]) }
                else if selectedTask.hasPrefix("esp.") { configuration=LaunchConfiguration(name:"ESP32 JTAG",type:"woody.esp-gdb",request:"attach",preLaunchTask:"esp.flash",program:"${artifact:esp.build:symbols}") }
                else { configuration=LaunchConfiguration(name:"Debug with LLDB",type:"woody.lldb",preLaunchTask:selectedTask.isEmpty ? nil:selectedTask,program:selectedTask.isEmpty ? activeDocument?.url?.path:"${artifact:\(selectedTask):executable}") }
                if configuration.console==nil { configuration.console="integratedTerminal" }
                service.selectedDevice=selectedDevice.isEmpty ? nil:selectedDevice
                service.boardConfiguration=boardConfiguration.isEmpty ? nil:boardConfiguration
                try await service.start(configuration:configuration,workspace:root,breakpoints:breakpoints,currentFile:activeDocument?.url)
            } catch {if workspaceGeneration==generation,!(error is CancellationError){report(error)}}
        }
    }
    func toggleBreakpoint(_ doc: DocumentBuffer, line: Int) {
        guard let path=doc.url?.path else { return }
        var values=breakpoints[path] ?? []; if values.contains(line) { values.removeAll{$0==line} } else { values.append(line) }; values.sort(); breakpoints[path]=values;breakpointStatuses.removeValue(forKey:path)
        editor.send("breakpoints",payload:["id":doc.id,"lines":values])
        if debugService.active {syncDebugBreakpoints(path:path,lines:values,documentID:doc.id)}
    }
    func syncDebugBreakpoints(path:String,lines:[Int],documentID:String) {
        let generation=workspaceGeneration,service=debugService
        Task {do{_ = try await service.setBreakpoints(path:path,lines:lines)}catch{if workspaceGeneration==generation{report(error)}}}
    }
    func refreshDebugFrame() async {
        let generation=workspaceGeneration,service=debugService
        do {let frames=try await service.stackTrace();guard workspaceGeneration==generation,service.state == .stopped else{return};stackFrames=frames;if let first=frames.first{await selectFrame(first)}}catch{if workspaceGeneration==generation,service.state == .stopped{report(error)}}
    }
    func selectFrame(_ frame: DebugStackFrame) async {
        selectedFrame=frame.id
        if let path=frame.path { openFile(URL(fileURLWithPath:path),position:LSPPosition(line:max(0,frame.line-1),character:max(0,frame.column-1))); if let doc=activeDocument { editor.send("execution",payload:["id":doc.id,"line":frame.line]) } }
        let generation=workspaceGeneration,service=debugService
        do {
            let scopes=try await service.scopes(frameID:frame.id)
            guard workspaceGeneration==generation,selectedFrame==frame.id,service.state == .stopped else{return};debugScopes=scopes
            if let first=scopes.first(where:{!$0.expensive}) ?? scopes.first {
                webSelectedScope=first.variablesReference
                let variables=try await service.variables(reference:first.variablesReference)
                guard workspaceGeneration==generation,selectedFrame==frame.id,service.state == .stopped else{return};debugVariables=variables
            }
        }catch{if workspaceGeneration==generation,service.state == .stopped{report(error)}}
    }
    func sendTerminalInput(_ bytes: ArraySlice<UInt8>) { let value=String(decoding:bytes,as:UTF8.self); if debugService.active { debugService.sendTerminalInput(value) } else if let standaloneProcess { standaloneProcess.sendInput(value) } else { taskService.sendInput(value) } }
    func resizeTerminal(columns: Int, rows: Int) { taskService.resizeTerminal(rows:UInt16(clamping:rows),columns:UInt16(clamping:columns)); debugService.resizeTerminal(rows:UInt16(clamping:rows),columns:UInt16(clamping:columns)) }
    func routeWebTerminalInput(_ text:String,session:String) {terminal.input(text,session:session)}
    func routeWebTerminalResize(columns:Int,rows:Int,session:String) {terminal.resize(columns:columns,rows:rows,session:session)}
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
        case "workbenchAction":await handleWorkbenchAction(payload["action"] as? String ?? "",payload["payload"] as? [String:Any] ?? [:])
        case "request":
            guard let id=payload["id"] as? String,let method=payload["method"] as? String else { return }
            do { let result=try await editorRequest(method,params:payload["params"] as? [String:Any] ?? [:]); editor.send("reply",payload:["id":id,"result":result]) }
            catch { editor.send("reply",payload:["id":id,"error":error.localizedDescription]) }
        case "summary":
            status.cursor="Ln \(payload["line"] as? Int ?? 1), Col \(payload["column"] as? Int ?? 1)"
            let from=payload["from"] as? Int ?? 0,to=payload["to"] as? Int ?? 0; status.selection=NSRange(location:from,length:max(0,to-from)); activeDocument?.selection=status.selection
        case "clean":
            if let id=payload["id"] as? String,let version=payload["version"] as? Int,let doc=documents.first(where:{$0.id==id}),doc.version==version {doc.markSaved(version:version);clearRecovery(doc);objectWillChange.send()}
        case "activePane": activePane=payload["pane"] as? Int ?? 0; if let id=payload["id"] as? String { activeID=id; status.language=activeDocument?.language ?? "plaintext" }
        case "attached": if let id=payload["id"] as? String { paneDocuments[payload["pane"] as? Int ?? 0]=id }
        case "cold": if let id=payload["id"] as? String,let doc=documents.first(where:{$0.id==id}),!doc.isDirty { rendererDocuments.remove(id); doc.unloadIfClean(); if let url=doc.url { await languages.closeDocument(uri:url) } }
        case "splitChanged":
            splitCount = payload["count"] as? Int ?? 1
            activePane = payload["active"] as? Int ?? 0
            if splitCount == 1 { paneDocuments[1] = nil }
            paneDocuments[activePane] = payload["id"] as? String
        case "breakpoint": if let id=payload["id"] as? String,let doc=documents.first(where:{$0.id==id}),let line=payload["line"] as? Int { toggleBreakpoint(doc,line:line) }
        case "breakpointsMoved":if let id=payload["id"] as? String,let doc=documents.first(where:{$0.id==id}),let path=doc.url?.path,let lines=payload["lines"] as? [Int],breakpoints[path] != lines {breakpoints[path]=lines;breakpointStatuses.removeValue(forKey:path);if debugService.active {syncDebugBreakpoints(path:path,lines:lines,documentID:id)}}
        case "command": if let id=payload["id"] as? String { execute(id) }
        case "error": errorMessage=payload["message"] as? String; appendOutput("Editor","JavaScript: \(payload)\n")
        default: break
        }
    }
    func editorRequest(_ method: String, params: [String:Any]) async throws -> Any {
        switch method {
        case "markdown.openLink":
            guard let id = params["id"] as? String, let raw = params["url"] as? String, let url = URL(string: raw) else { return false }
            return try openMarkdownLink(documentID: id, url: url)
        case "clipboard.read":return NSPasteboard.general.string(forType:.string) ?? ""
        case "clipboard.write":NSPasteboard.general.clearContents();NSPasteboard.general.setString(params["text"] as? String ?? "",forType:.string);return true
        case "workspace.openExternal":if let raw=params["url"] as? String,let url=URL(string:raw,relativeTo:activeDocument?.url?.deletingLastPathComponent() ?? root) {if url.isFileURL{openFile(url);return true};if ["http","https","mailto"].contains(url.scheme ?? ""){return NSWorkspace.shared.open(url)}};return false
        default:break
        }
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

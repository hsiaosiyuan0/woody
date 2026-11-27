import AppKit
import WoodyCore

extension WorkspaceModel {
    func commandContext(focus: String) -> [String: String] {
        ["editorFocus": String(focus == "editor"), "inputFocus": String(focus == "input"),
         "terminalFocus": String(focus == "terminal"), "workspaceOpen": String(workspace != nil || activeDocument != nil),
         "debugState": debugState.rawValue, "editorLangId": activeDocument?.language ?? "plaintext",
         "deviceConnected": String(!selectedDevice.isEmpty), "suggestVisible": "false", "paletteVisible": String(paletteVisible)]
    }

    var commands: [AppCommand] {
        var commands:[AppCommand]=[
            .init(id: "woody.shell.install", title: "Install 'woody' Command in PATH", category: "Shell Command"),
            .init(id:"woody.file.open",title:"Open File…",category:"File",shortcut:"⌘O"),.init(id:"woody.workspace.open",title:"Open Folder…",category:"File",shortcut:"⌘⇧O"),.init(id:"woody.file.new",title:"New File",category:"File",shortcut:"⌘N"),.init(id:"woody.file.save",title:"Save",category:"File",shortcut:"⌘S"),.init(id:"woody.file.saveAll",title:"Save All",category:"File"),.init(id:"woody.file.saveAs",title:"Save As…",category:"File",shortcut:"⌘⇧S"),
            .init(id:"woody.editor.find",title:"Find / Replace",category:"Editor",shortcut:"⌘F"),.init(id:"woody.editor.gotoLine",title:"Go to Line…",category:"Editor",shortcut:"⌃G"),.init(id:"woody.editor.format",title:"Format Document",category:"Editor",shortcut:"⇧⌥F"),.init(id:"woody.editor.definition",title:"Go to Definition",category:"Editor",shortcut:"F12"),.init(id:"woody.editor.rename",title:"Rename Symbol…",category:"Editor",shortcut:"F2"),.init(id:"woody.editor.references",title:"Find References",category:"Editor"),.init(id:"woody.editor.comment",title:"Toggle Line Comment",category:"Editor",shortcut:"⌘/"),.init(id:"woody.editor.complete",title:"Show Completions",category:"Editor",shortcut:"⌃Space"),.init(id:"woody.editor.split",title:"Toggle Split Editor",category:"View",shortcut:"⌘\\"),.init(id:"woody.editor.openFull",title:"Open Full File for Editing",category:"Editor"),
            .init(id:"woody.build",title:"Build Selected Target",category:"Build",shortcut:"⌘B"),.init(id:"woody.run",title:"Build and Run",category:"Build"),.init(id:"woody.task.cancel",title:"Cancel Running Task",category:"Build"),.init(id:"woody.debug.start",title:debugState == .stopped ? "Continue Debugging":"Start Debugging",category:"Debug",shortcut:"F5"),.init(id:"woody.debug.stop",title:"Stop Debugging",category:"Debug",shortcut:"⇧F5"),.init(id:"woody.debug.pause",title:"Pause Debugger",category:"Debug"),.init(id:"woody.debug.next",title:"Step Over",category:"Debug",shortcut:"F10"),.init(id:"woody.debug.stepIn",title:"Step Into",category:"Debug",shortcut:"F11"),.init(id:"woody.debug.stepOut",title:"Step Out",category:"Debug",shortcut:"⇧F11"),
            .init(id:"woody.esp.configure",title:"Select ESP-IDF SDK…",category:"ESP-IDF"),.init(id:"woody.esp.flash",title:"Flash Selected Device",category:"ESP-IDF"),.init(id:"woody.esp.monitor",title:"Start Serial Monitor",category:"ESP-IDF"),.init(id:"woody.esp.menuconfig",title:"Open Menuconfig",category:"ESP-IDF"),
            .init(id:"woody.settings",title:"Settings…",category:"Woody",shortcut:"⌘,"),.init(id:"woody.theme.import",title:"Import Theme…",category:"Appearance"),.init(id:"woody.keybindings.open",title:"Edit Keyboard Shortcuts JSON",category:"Settings"),.init(id:"woody.language.tools",title:"Language Tools…",category:"Language"),.init(id:"woody.language.restart",title:"Restart Language Services",category:"Language"),.init(id:"woody.plugins.install",title:"Install Local Extension…",category:"Extensions"),.init(id:"woody.workspace.tasks",title:"Edit Tasks Configuration",category:"Build"),.init(id:"woody.workspace.launch",title:"Edit Debug Configurations",category:"Debug"),.init(id:"woody.panel.toggle",title:"Toggle Bottom Panel",category:"View",shortcut:"⌘J"),.init(id:"woody.sidebar.toggle",title:"Toggle Sidebar",category:"View"),.init(id:"woody.files.quickOpen",title:"Quick Open",category:"View",shortcut:"⌘P")
        ]
        if activeDocument?.language == "markdown" {
            commands.append(.init(id:"woody.editor.markdownPreview", title:"Toggle Markdown Preview", category:"View", shortcut:"⌘⇧V"))
        }
        commands += plugins.commands.map{AppCommand(id:$0.id,title:$0.title,category:$0.category)}
        commands += tasks.map{AppCommand(id:"woody.task.run:\($0.id)",title:$0.label,category:"Tasks")}
        return commands
    }
    func execute(_ command: String, args: Any? = nil) {
        paletteVisible=false
        switch command {
        case "woody.shell.install": Task { await installShellCommand() }
        case "woody.file.open": chooseFile()
        case "woody.workspace.open": chooseWorkspace()
        case "woody.file.new": newFile()
        case "woody.file.save": Task { do { try await save() } catch is CancellationError {} catch { report(error) } }
        case "woody.file.saveAll": Task { do { try await saveAll() } catch is CancellationError {} catch { report(error) } }
        case "woody.file.saveAs": Task { do { try await save(saveAs:true) } catch is CancellationError {} catch { report(error) } }
        case "woody.file.close": if let doc=activeDocument { Task { await close(doc) } }
        case "woody.commands.showPalette": quickOpen=false; paletteVisible=true
        case "woody.files.quickOpen": quickOpen=true; paletteVisible=true
        case "woody.editor.split", "woody.editor.markdownPreview":
            let options = args as? [String: Any] ?? [:]
            if let id = options["documentID"] as? String {
                guard let doc = documents.first(where: { $0.id == id }),
                      command != "woody.editor.markdownPreview" || doc.language == "markdown" else { return }
                if activeID != id {
                    let previousPane = activePane
                    if let pane = (0..<splitCount).first(where: { paneDocuments[$0] == id }) { activePane = pane }
                    activate(doc)
                    guard activeID == id else { activePane = previousPane; return }
                }
            }
            if command == "woody.editor.split" {
                editor.send("split", payload: options)
            } else {
                editor.send("command", payload: ["id": command, "args": options])
            }
        case "woody.editor.format": Task { do { try await formatDocument() } catch { report(error) } }
        case "woody.editor.definition": Task { do { try await definition() } catch { report(error) } }
        case "woody.editor.rename": Task { do { try await renameSymbol() } catch { report(error) } }
        case "woody.editor.references": Task { do { guard let doc=activeDocument,let uri=doc.url else { return }; try await editor.flush(); await languageTail?.value; let references=try await languages.references(uri:uri,position:cursorPosition()); searchResults=references.map{SearchHit(url:$0.uri,line:$0.range.start.line+1,text:"Reference")}; sidebar="search"; sidebarVisible=true } catch { report(error) } }
        case "woody.editor.openFull": if let doc=activeDocument,let url=doc.url,doc.isRangePreview { Task { await close(doc); openFile(url,full:true) } }
        case let id where id.hasPrefix("woody.editor."): editor.send("command",payload:["id":id,"args":args as Any? ?? [:]])
        case "woody.build": runTask()
        case "woody.run": runProgram()
        case "woody.task.cancel": taskService.cancel(); standaloneProcess?.cancel()
        case "woody.debug.start":
            if let id = (args as? [String: Any])?["launchID"] as? String {
                guard !debugService.active, launches.contains(where: { $0.id == id }) else { return }
                selectedLaunch = id
            }
            startDebug()
        case "woody.debug.stop": Task { await debugService.stop() }
        case "woody.debug.pause": Task { do { try await debugService.pause() } catch { report(error) } }
        case "woody.debug.next": Task { do { try await debugService.stepOver() } catch { report(error) } }
        case "woody.debug.stepIn": Task { do { try await debugService.stepIn() } catch { report(error) } }
        case "woody.debug.stepOut": Task { do { try await debugService.stepOut() } catch { report(error) } }
        case "woody.esp.configure": chooseIDF()
        case "woody.esp.flash": runTask("esp.flash")
        case "woody.esp.monitor": runTask("esp.monitor")
        case "woody.esp.menuconfig": runTask("esp.menuconfig")
        case "woody.settings": openSettings()
        case "woody.language.tools":
            openSettings(tab: "tools")
            Task { await refreshTools() }
        case "woody.language.restart": Task { await languages.restartAll(); if let doc=activeDocument { connectLanguage(doc) } }
        case "woody.keybindings.open": openConfiguration(settings.userDirectory.appendingPathComponent("keybindings.json"),template:["version":"1","bindings":[]])
        case "woody.workspace.tasks": if workspace==nil { chooseWorkspace() } else { openConfiguration(root.appendingPathComponent(".woody/tasks.json"),template:["version":"1","tasks":[]]) }
        case "woody.workspace.launch": if workspace==nil { chooseWorkspace() } else { openConfiguration(root.appendingPathComponent(".woody/launch.json"),template:["version":"1","configurations":[]]) }
        case "woody.theme.import": let panel=NSOpenPanel(); panel.allowedContentTypes=[.json]; if panel.runModal() == .OK,let url=panel.url { do { try settings.importTheme(url) } catch { report(error) } }
        case "woody.plugins.install": installPlugin()
        case "woody.panel.toggle": panelVisible.toggle()
        case "woody.sidebar.toggle": sidebarVisible.toggle()
        case "woody.search": sidebar="search"; sidebarVisible=true
        case let id where id.hasPrefix("woody.task.run:"): runTask(String(id.dropFirst("woody.task.run:".count)))
        default: Task { do { let result=try await plugins.execute(command:command,arguments:args,workspace:root); if !(result is NSNull) { appendOutput("Extensions","\(result)\n") } } catch { report(error) } }
        }
    }
    private func installShellCommand() async {
        guard let resources = Bundle.main.resourceURL else { return }
        let launcher = resources.appendingPathComponent("bin/woody")
        do {
            let result = try await TaskProcess().run(.init(executable: launcher.path, arguments: ["--install"], directory: resources))
            let alert = NSAlert()
            alert.messageText = result.exitCode == 0 ? "Shell command installed" : "Couldn’t install the shell command"
            alert.informativeText = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if let window = NSApp.mainWindow { _ = await alert.beginSheetModal(for: window) }
            else { alert.runModal() }
        } catch { report(error) }
    }

    func openConfiguration(_ url: URL, template: [String:Any]) {
        do { try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true); if !FileManager.default.fileExists(atPath:url.path) { try JSONSerialization.data(withJSONObject:template,options:[.prettyPrinted,.sortedKeys]).write(to:url,options:.atomic) }; openFile(url) } catch { report(error) }
    }
    private func openSettings(tab: String? = nil) {
        editor.webView.window?.showWorkspace()
        if let tab { settingsTab = tab }
        webSettingsDirty = true
        settingsVisible = true
    }
    func installPlugin() {
        let panel=NSOpenPanel(); panel.canChooseDirectories=true; panel.canChooseFiles=false; panel.message="Choose a folder containing woody-plugin.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                _ = try await plugins.install(directory: url)
                openSettings(tab: "extensions")
            } catch { report(error) }
        }
    }
}

@MainActor final class KeyboardRouter {
    weak var model: WorkspaceModel?
    var monitor: Any?
    var chord: String?
    var chordDeadline=Date.distantPast
    init(model: WorkspaceModel) { self.model=model }
    func start() {
        guard monitor==nil else { return }
        monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }
    func handle(_ event: NSEvent) -> NSEvent? {
        guard let model else { return event }
        if model.paletteVisible { if event.keyCode==53 { model.paletteVisible=false; model.editor.send("focus"); return nil }; return event }
        if model.settingsVisible { return event }
        let focused=model.editor.hasFocus
        let functionKey:Set<UInt16>=[122,120,99,118,96,97,98,100,101,109,103,111]
        if (focused || ["input","terminal"].contains(model.webFocusContext)),!functionKey.contains(event.keyCode),event.modifierFlags.intersection([.command,.control,.option]).isEmpty { return event }
        let key=normalized(event)
        let prefix=(chord != nil && Date()<chordDeadline) ? chord!+" ":""
        chord=nil
        let match=prefix+key
        let focus = model.webFocusContext == "editor" && !focused ? "chrome" : model.webFocusContext
        let context = model.commandContext(focus: focus)
        let bindings=model.settings.bindings().reversed()
        var disabled=Set<String>()
        var suppressBuiltIn=false
        for binding in bindings {
            guard let bindingKey=binding["key"] as? String,let command=binding["command"] as? String else { continue }
            if let when=binding["when"] as? String,!WhenExpression.evaluate(when,context:context) { continue }
            if binding["disabled"] as? Bool==true { disabled.insert(bindingKey+"|"+command); if bindingKey==match{suppressBuiltIn=true}; continue }
            if disabled.contains(bindingKey+"|"+command) { continue }
            if bindingKey==match { if focused,model.editor.webView.window?.firstResponder?.hasMarkedTextValue == true { return event }; model.execute(command,args:binding["args"]); return nil }
            if bindingKey.hasPrefix(match+" ") { chord=match; chordDeadline=Date().addingTimeInterval(1); model.status.detail="\(match)…"; return nil }
        }
        return suppressBuiltIn ? nil:event
    }
    func normalized(_ event: NSEvent) -> String {
        var modifiers:[String]=[]
        if event.modifierFlags.contains(.command) { modifiers.append("cmd") }; if event.modifierFlags.contains(.control) { modifiers.append("ctrl") }; if event.modifierFlags.contains(.option) { modifiers.append("alt") }; if event.modifierFlags.contains(.shift) { modifiers.append("shift") }
        let names:[UInt16:String]=[49:"space",36:"enter",53:"escape",48:"tab",51:"backspace",117:"delete",123:"left",124:"right",125:"down",126:"up",122:"f1",120:"f2",99:"f3",118:"f4",96:"f5",97:"f6",98:"f7",100:"f8",101:"f9",109:"f10",103:"f11",111:"f12"]
        let key=names[event.keyCode] ?? event.charactersIgnoringModifiers?.lowercased() ?? ""
        return (modifiers+[key]).joined(separator:"+")
    }
    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
}

private extension NSResponder {
    var hasMarkedTextValue: Bool { (self as? NSTextInputClient)?.hasMarkedText() ?? false }
}

enum WhenExpression {
    static func evaluate(_ expression: String, context: [String:String]) -> Bool {
        let pattern="&&|\\|\\||==|!=|!|\\(|\\)|'[^']*'|\"[^\"]*\"|[A-Za-z_][A-Za-z0-9_]*"
        guard let regex=try? NSRegularExpression(pattern:pattern) else { return false }
        let source=expression as NSString
        let tokens=regex.matches(in:expression,range:NSRange(location:0,length:source.length)).map{source.substring(with:$0.range)}
        var index=0
        func atom() -> String {
            guard index<tokens.count else { return "false" }; let item=tokens[index]; index+=1
            if item=="!" { return String(atom() != "true") }
            if item=="(" { let result=disjunction(); if index<tokens.count,tokens[index]==")" { index+=1 }; return String(result) }
            if item.hasPrefix("'") || item.hasPrefix("\"") { return String(item.dropFirst().dropLast()) }
            return context[item] ?? item
        }
        func comparison() -> Bool { let left=atom(); if index<tokens.count,["==","!="].contains(tokens[index]) { let op=tokens[index]; index+=1; let right=atom(); return op=="==" ? left==right:left != right }; return left=="true" }
        func conjunction() -> Bool { var result=comparison(); while index<tokens.count,tokens[index]=="&&" { index+=1; let next=comparison(); result=result&&next }; return result }
        func disjunction() -> Bool { var result=conjunction(); while index<tokens.count,tokens[index]=="||" { index+=1; let next=conjunction(); result=result||next }; return result }
        return disjunction() && index==tokens.count
    }
}

import AppKit
import SwiftUI
import WoodyCore

struct WorkspaceView: View {
    @ObservedObject var model: WorkspaceModel
    @State private var panelHeight: CGFloat = 240
    @State private var dragStart: CGFloat?
    var body: some View {
        ZStack(alignment:.top) {
            VStack(spacing:0) {
                toolbar
                Rectangle().fill(model.theme.border).frame(height:1)
                HStack(spacing:0) {
                    activityBar
                    if model.sidebarVisible {
                        SidebarPane(model:model).frame(width:250)
                        Rectangle().fill(model.theme.border).frame(width:1)
                    }
                    VStack(spacing:0) {
                        DocumentTabs(model:model)
                        breadcrumbs
                        if let doc=model.activeDocument,doc.isRangePreview || doc.isLarge {
                            HStack(spacing:8) { Image(systemName:"info.circle"); Text(doc.isRangePreview ? "Read-only range preview · First 4 MiB":"Lightweight editing · Expensive language features are paused"); Spacer(); if doc.isRangePreview { Button("Open Full File"){model.execute("woody.editor.openFull")} } }.font(.system(size:11)).padding(.horizontal,12).padding(.vertical,6).background(model.theme.elevated)
                        }
                        EditorSurface(controller:model.editor).frame(maxWidth:.infinity,maxHeight:.infinity)
                        if model.panelVisible {
                            Rectangle().fill(model.theme.border).frame(height:4).contentShape(Rectangle()).onHover{inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }.gesture(DragGesture().onChanged{value in if dragStart==nil { dragStart=panelHeight }; panelHeight=min(560,max(130,(dragStart ?? panelHeight)-value.translation.height)) }.onEnded{_ in dragStart=nil})
                            BottomPanel(model:model).frame(height:panelHeight)
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }
                Rectangle().fill(model.theme.border).frame(height:1)
                WorkspaceStatusBar(model:model,status:model.status,problems:model.problems)
            }.background(model.theme.background)
            if model.paletteVisible { Color.black.opacity(0.25).ignoresSafeArea().onTapGesture{model.paletteVisible=false}; CommandPalette(model:model).padding(.top,64).zIndex(10) }
        }
        .foregroundStyle(model.theme.foreground)
        .font(.system(size:13))
        .preferredColorScheme(model.theme.isDark ? .dark:.light)
        .frame(minWidth:960,minHeight:640)
        .sheet(isPresented:$model.settingsVisible){SettingsPanel(model:model)}
        .sheet(isPresented:$model.languageToolsVisible){LanguageToolsPanel(model:model)}
        .alert("Woody",isPresented:Binding(get:{model.errorMessage != nil},set:{if !$0 { model.errorMessage=nil }})){Button("OK"){model.errorMessage=nil}} message:{Text(model.errorMessage ?? "")}
        .onAppear{model.keyboard.start()}
    }
    var toolbar: some View {
        HStack(spacing:12) {
            Text("Woody").font(.system(size:13,weight:.semibold))
            Rectangle().fill(model.theme.border).frame(width:1,height:18)
            Button{model.chooseWorkspace()} label:{HStack(spacing:7){Image(systemName:"folder"); Text(model.workspace?.lastPathComponent ?? "Open Folder").lineLimit(1)}}.buttonStyle(.plain).help(model.workspace?.path ?? "Open a workspace")
            if let root=model.workspace { Text(root.deletingLastPathComponent().path.replacingOccurrences(of:FileManager.default.homeDirectoryForCurrentUser.path,with:"~")).font(.system(size:11)).foregroundStyle(model.theme.secondary).lineLimit(1).truncationMode(.middle) }
            Spacer(minLength:8)
            if !model.tasks.isEmpty {
                Picker("Target",selection:$model.selectedTask){ForEach(model.tasks){item in Text(item.label).tag(item.id)}}.labelsHidden().frame(maxWidth:260).help("Build target")
            }
            if model.taskRunning { ProgressView().controlSize(.small); Button{model.execute("woody.task.cancel")}label:{Image(systemName:"stop.fill")}.help("Cancel Task") }
            else { Button{model.execute("woody.build")}label:{Label("Build",systemImage:"hammer")}.help("Build · ⌘B").disabled(model.selectedTask.isEmpty) }
            Menu {
                Button("Build and Run"){model.execute("woody.run")}
                Button("Start Debugging"){model.execute("woody.debug.start")}
                Divider()
                ForEach(model.launches){launch in Button(launch.name){model.selectedLaunch=launch.id; model.startDebug()}}
                Button("Edit Debug Configurations…"){model.execute("woody.workspace.launch")}
            } label:{Label(model.debugState == .stopped ? "Continue":"Debug",systemImage:model.debugState == .stopped ? "play.fill":"ladybug")}.menuStyle(.borderlessButton).fixedSize().padding(.horizontal,10).padding(.vertical,6).background(model.theme.accent.opacity(0.85)).foregroundStyle(model.theme.isDark ? Color(hex:"21252b"):.white).clipShape(RoundedRectangle(cornerRadius:5))
        }.controlSize(.small).padding(.leading,80).padding(.trailing,18).frame(height:52)
    }
    var activityBar: some View {
        VStack(spacing:6) {
            ForEach([("files","doc"), ("search","magnifyingglass"), ("debug","ladybug"), ("extensions","square.grid.2x2")],id:\.0){value in
                Button{if model.sidebar==value.0 {model.sidebarVisible.toggle()}else{model.sidebar=value.0;model.sidebarVisible=true}}label:{Image(systemName:value.1).font(.system(size:17)).frame(width:44,height:42).foregroundStyle(model.sidebar==value.0 && model.sidebarVisible ? model.theme.foreground:model.theme.secondary).overlay(alignment:.leading){if model.sidebar==value.0 && model.sidebarVisible {Rectangle().fill(model.theme.accent).frame(width:2)}}}.buttonStyle(.plain).help(value.0.capitalized).accessibilityLabel(value.0.capitalized)
            }
            Spacer()
            Button{model.languageToolsVisible=true;Task{await model.refreshTools()}}label:{Image(systemName:"wrench.and.screwdriver").font(.system(size:16)).frame(width:44,height:38)}.buttonStyle(.plain).help("Language Tools")
            Button{model.settingsVisible=true}label:{Image(systemName:"gearshape").font(.system(size:17)).frame(width:44,height:42)}.buttonStyle(.plain).help("Settings · ⌘,")
        }.padding(.top,8).frame(width:44).background(model.theme.background)
    }
    var breadcrumbs: some View {
        HStack(spacing:8) {
            if let url=model.activeDocument?.url { Text(model.workspace?.lastPathComponent ?? url.deletingLastPathComponent().lastPathComponent); Image(systemName:"chevron.right").font(.system(size:8)); Text(url.path.replacingOccurrences(of:(model.workspace?.path ?? url.deletingLastPathComponent().path)+"/",with:"")).lineLimit(1).truncationMode(.middle) }
            else { Text(model.activeDocument?.title ?? "Workspace") }
            Spacer()
            if model.debugState == .stopped || model.debugState == .running {
                DebugControls(model:model)
            }
            Button{model.editor.send("split")}label:{Image(systemName:"rectangle.split.2x1")}.buttonStyle(.plain).help("Split Editor · ⌘\\")
        }.font(.system(size:11)).foregroundStyle(model.theme.secondary).padding(.horizontal,14).frame(height:28).background(model.theme.editorBackground)
    }
}

struct DocumentTabs: View {
    @ObservedObject var model: WorkspaceModel
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:0) {
                    ForEach(model.documents){doc in
                        HStack(spacing:9) {
                            Text(symbol(doc.language)).font(.system(size:11,weight:.medium,design:.monospaced)).foregroundStyle(model.theme.accent)
                            Text(doc.title).lineLimit(1).font(.system(size:12)).foregroundStyle(doc.id==model.activeID ? model.theme.foreground:model.theme.secondary)
                            if doc.isDirty {Circle().fill(model.theme.secondary).frame(width:6,height:6)}
                            Button{Task{await model.close(doc)}}label:{Image(systemName:"xmark").font(.system(size:9)).frame(width:14,height:18)}.buttonStyle(.plain).help("Close \(doc.title)")
                        }.padding(.horizontal,14).frame(height:34).background(doc.id==model.activeID ? model.theme.editorBackground:model.theme.background).overlay(alignment:.top){if doc.id==model.activeID{Rectangle().fill(model.theme.accent).frame(height:2)}}.overlay(alignment:.trailing){Rectangle().fill(model.theme.border).frame(width:1)}.contentShape(Rectangle()).onTapGesture{model.activate(doc)}.contextMenu{Button("Save"){Task{try? await model.save(doc)}}; Button("Reveal in Finder"){if let url=doc.url{NSWorkspace.shared.activateFileViewerSelecting([url])}}; Button("Copy Path"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(doc.url?.path ?? doc.title,forType:.string)}; Divider();Button("Close"){Task{await model.close(doc)}}}.id(doc.id)
                    }
                    Spacer(minLength:0)
                }
            }.frame(height:34).background(model.theme.background).onChange(of:model.activeID){_,id in if let id{proxy.scrollTo(id)}}
        }
    }
    func symbol(_ language: String) -> String { ["c":"C","cpp":"C++","swift":"S","python":"Py","go":"Go","typescript":"TS","typescriptreact":"TSX","javascript":"JS"][language] ?? "≡" }
}

struct SidebarPane: View {
    @ObservedObject var model: WorkspaceModel
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack{Text(["files":"EXPLORER","search":"SEARCH","debug":"RUN AND DEBUG","extensions":"EXTENSIONS"][model.sidebar] ?? "EXPLORER").font(.system(size:10,weight:.semibold)).tracking(0.7).foregroundStyle(model.theme.secondary);Spacer();Menu{Button("Refresh"){model.refreshFiles();model.refreshTasks()};Button("Open Folder…"){model.chooseWorkspace()};Button("New File"){model.newFile()}}label:{Image(systemName:"ellipsis")}.menuStyle(.borderlessButton).fixedSize()}.padding(.horizontal,16).frame(height:36)
            switch model.sidebar {
            case "search": WorkspaceSearchPane(model:model)
            case "debug": DebugSidebar(model:model)
            case "extensions": ExtensionsPane(model:model)
            default:
                if let workspace=model.workspace {
                    HStack(spacing:7){Image(systemName:"chevron.down").font(.system(size:9));Text(workspace.lastPathComponent.uppercased()).font(.system(size:11,weight:.semibold));Spacer()}.padding(.horizontal,14).frame(height:28)
                    ScrollView{LazyVStack(alignment:.leading,spacing:0){ForEach(model.rootItems){FileTreeRow(item:$0,level:0,model:model)}}.padding(.bottom,14)}
                    if model.tasks.contains(where:{$0.id.hasPrefix("esp.")}) {ESPContextCard(model:model)}
                } else { VStack(alignment:.leading,spacing:14){Text("Open a folder to explore your project.").foregroundStyle(model.theme.secondary);Button("Open Folder…"){model.chooseWorkspace()};Button("Open File…"){model.chooseFile()}}.font(.system(size:12)).padding(18);Spacer() }
            }
        }.background(model.theme.background)
    }
}

struct FileTreeRow: View {
    var item: FileItem
    var level: Int
    @ObservedObject var model: WorkspaceModel
    @State private var expanded=false
    @State private var children:[FileItem]=[]
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:7) {
                Image(systemName:expanded ? "chevron.down":"chevron.right").font(.system(size:8)).frame(width:8).opacity(item.directory ? 1:0)
                if item.directory {Image(systemName:expanded ? "folder.fill":"folder").foregroundStyle(model.theme.secondary).font(.system(size:12))}else{Text(DocumentTabs(model:model).symbol(DocumentBuffer.language(for:item.url))).font(.system(size:10,weight:.medium,design:.monospaced)).foregroundStyle(model.theme.accent).frame(width:18)}
                Text(item.name).lineLimit(1).truncationMode(.middle).foregroundStyle(model.activeDocument?.url==item.url ? model.theme.foreground:model.theme.secondary)
                Spacer(minLength:0)
            }.font(.system(size:12)).padding(.leading,14+CGFloat(level)*13).padding(.trailing,12).frame(height:26).background(model.activeDocument?.url==item.url ? model.theme.elevated:Color.clear).contentShape(Rectangle()).onTapGesture{
                if item.directory {expanded.toggle();if expanded{Task{children=await Task.detached{FileItem.children(item.url)}.value}}}else{model.openFile(item.url)}
            }.contextMenu{Button("Reveal in Finder"){NSWorkspace.shared.activateFileViewerSelecting([item.url])};Button("Copy Path"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(item.url.path,forType:.string)}}
            if expanded {ForEach(children){child in FileTreeRow(item:child,level:level+1,model:model)}}
        }
    }
}

struct WorkspaceSearchPane: View {
    @ObservedObject var model: WorkspaceModel
    @State private var query=""
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack{TextField("Search in files",text:$query).textFieldStyle(.roundedBorder).onSubmit{model.search(query)};Button{model.search(query)}label:{Image(systemName:"arrow.right")}.help("Search")}.padding(.horizontal,12)
            if model.searching {ProgressView().controlSize(.small).padding(.leading,14)}else if !model.searchResults.isEmpty{Text("\(model.searchResults.count) results").font(.system(size:11)).foregroundStyle(model.theme.secondary).padding(.horizontal,14)}
            ScrollView{LazyVStack(alignment:.leading,spacing:0){ForEach(model.searchResults){hit in Button{model.openFile(hit.url,position:LSPPosition(line:hit.line-1,character:0))}label:{VStack(alignment:.leading,spacing:4){HStack{Text(hit.url.lastPathComponent).fontWeight(.medium);Spacer();Text("\(hit.line)").foregroundStyle(model.theme.secondary)};Text(hit.text).foregroundStyle(model.theme.secondary).lineLimit(2)}.font(.system(size:11)).padding(.horizontal,14).padding(.vertical,9).frame(maxWidth:.infinity,alignment:.leading)}.buttonStyle(.plain)}}}
            Spacer(minLength:0)
        }
    }
}

struct ESPContextCard: View {
    @ObservedObject var model: WorkspaceModel
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("ESP-IDF CONTEXT").font(.system(size:10,weight:.semibold)).foregroundStyle(model.theme.secondary)
            HStack{Circle().fill(model.taskService.idfRoot==nil ? Color.orange:Color.green).frame(width:6,height:6);Text(model.taskService.idfRoot?.lastPathComponent ?? "Select SDK").font(.system(size:11,weight:.medium))}
            if !model.idfTargets.isEmpty{HStack{Picker("Chip",selection:$model.selectedChip){ForEach(model.idfTargets,id:\.self){Text($0).tag($0)}}.labelsHidden();Button("Set"){model.setESPTarget()}.controlSize(.small).help("Regenerate SDK configuration for this target")}}
            Picker("Device",selection:$model.selectedDevice){Text("Choose a serial port").tag("");ForEach(model.serialPorts,id:\.self){Text($0.replacingOccurrences(of:"/dev/",with:"")).tag($0)}}.font(.system(size:11))
            TextField("OpenOCD board/profile.cfg",text:$model.boardConfiguration).textFieldStyle(.roundedBorder).font(.system(size:10)).onSubmit{model.settings.set("idf.board",value:model.boardConfiguration)}
            HStack{Button("Flash"){model.runTask("esp.flash")};Button("Monitor"){model.runTask("esp.monitor")}}.controlSize(.small)
            HStack{Button("Configure SDK…"){model.chooseIDF()};Spacer();Button{model.refreshSerialPorts()}label:{Image(systemName:"arrow.clockwise")}}.buttonStyle(.plain).font(.system(size:11)).foregroundStyle(model.theme.accent)
        }.padding(12).background(model.theme.elevated).clipShape(RoundedRectangle(cornerRadius:6)).padding(14)
    }
}

struct DebugControls: View {
    @ObservedObject var model: WorkspaceModel
    var body: some View {
        HStack(spacing:12){Button{model.debugState == .stopped ? model.startDebug():model.execute("woody.debug.pause")}label:{Image(systemName:model.debugState == .stopped ? "play.fill":"pause.fill")}.help("Continue / Pause");Button{model.execute("woody.debug.next")}label:{Image(systemName:"arrow.turn.down.right")}.help("Step Over").disabled(model.debugState != .stopped);Button{model.execute("woody.debug.stepIn")}label:{Image(systemName:"arrow.down.to.line")}.help("Step In").disabled(model.debugState != .stopped);Button{model.execute("woody.debug.stepOut")}label:{Image(systemName:"arrow.up.to.line")}.help("Step Out").disabled(model.debugState != .stopped);Button{model.execute("woody.debug.stop")}label:{Image(systemName:"stop.fill")}.help("Stop")}.buttonStyle(.plain).foregroundStyle(model.theme.accent)
    }
}

struct DebugSidebar: View {
    @ObservedObject var model: WorkspaceModel
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                if !model.launches.isEmpty {Picker("Configuration",selection:$model.selectedLaunch){ForEach(model.launches){Text($0.name).tag($0.id)}}.labelsHidden()}
                HStack{Button(model.debugState == .stopped ? "Continue":"Start Debugging"){model.startDebug()};Spacer();if model.debugService.active{Button{model.execute("woody.debug.stop")}label:{Image(systemName:"stop.fill")}}}.controlSize(.small)
                Text(model.debugState.rawValue.capitalized).font(.system(size:11)).foregroundStyle(model.theme.secondary)
                section("CALL STACK")
                if model.stackFrames.isEmpty {Text(model.debugState == .running ? "Running…":"Pause at a breakpoint to inspect frames.").font(.system(size:11)).foregroundStyle(model.theme.secondary)}
                ForEach(model.stackFrames){frame in Button{Task{await model.selectFrame(frame)}}label:{VStack(alignment:.leading,spacing:3){Text(frame.name).lineLimit(1);if let path=frame.path{Text("\(URL(fileURLWithPath:path).lastPathComponent):\(frame.line)").foregroundStyle(model.theme.secondary)}}.font(.system(size:11)).padding(6).frame(maxWidth:.infinity,alignment:.leading).background(model.selectedFrame==frame.id ? model.theme.elevated:.clear)}.buttonStyle(.plain)}
                section("VARIABLES")
                ForEach(model.debugVariables){variable in DebugVariableRow(variable:variable,model:model)}
                section("BREAKPOINTS")
                ForEach(model.breakpoints.keys.sorted(),id:\.self){path in ForEach(model.breakpoints[path] ?? [],id:\.self){line in HStack(spacing:6){Image(systemName:"circle.fill").foregroundStyle(Color(hex:"e06c75")).font(.system(size:8));Button("\(URL(fileURLWithPath:path).lastPathComponent):\(line)"){model.openFile(URL(fileURLWithPath:path),position:LSPPosition(line:line-1,character:0))}.buttonStyle(.plain);Spacer();Button{if let doc=model.documents.first(where:{$0.url?.path==path}){model.toggleBreakpoint(doc,line:line)}}label:{Image(systemName:"xmark")}.buttonStyle(.plain)}.font(.system(size:11))}}
                Button("Edit launch.json…"){model.execute("woody.workspace.launch")}.font(.system(size:11)).foregroundStyle(model.theme.accent).buttonStyle(.plain)
                if model.tasks.contains(where:{$0.id.hasPrefix("esp.")}) {ESPContextCard(model:model)}
            }.padding(14)
        }
    }
    func section(_ title: String) -> some View {Text(title).font(.system(size:10,weight:.semibold)).foregroundStyle(model.theme.secondary).padding(.top,8)}
}

struct DebugVariableRow: View {
    let variable: DebugVariable
    @ObservedObject var model: WorkspaceModel
    @State private var expanded=false
    @State private var children:[DebugVariable]=[]
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            HStack(alignment:.top,spacing:5){if variable.variablesReference>0{Button{expanded.toggle();if expanded{Task{do{children=try await model.debugService.variables(reference:variable.variablesReference)}catch{model.report(error)}}}}label:{Image(systemName:expanded ? "chevron.down":"chevron.right").font(.system(size:8))}.buttonStyle(.plain)};Text(variable.name).foregroundStyle(model.theme.accent);Text(variable.value).textSelection(.enabled).foregroundStyle(model.theme.foreground).lineLimit(3);Spacer(minLength:0)}.font(.system(size:11,design:.monospaced)).help(variable.type ?? "")
            if expanded {ForEach(children){child in DebugVariableRow(variable:child,model:model).padding(.leading,12)}}
        }
    }
}

struct BottomPanel: View {
    @ObservedObject var model: WorkspaceModel
    @State private var evaluation=""
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:20){ForEach(["Problems","Build","Debug Console","Terminal","Serial"],id:\.self){tab in Button{model.panelTab=tab;model.output.select(tab)}label:{Text(tab).font(.system(size:12,weight:model.panelTab==tab ? .medium:.regular)).foregroundStyle(model.panelTab==tab ? model.theme.foreground:model.theme.secondary).padding(.vertical,9).overlay(alignment:.bottom){if model.panelTab==tab{Rectangle().fill(model.theme.accent).frame(height:2)}}}.buttonStyle(.plain)};Spacer();if model.panelTab != "Problems"{Button{model.output.clear()}label:{Image(systemName:"trash")}.help("Clear Display");Button{model.output.revealLogs()}label:{Image(systemName:"folder")}.help("Saved Logs")};Button{model.panelVisible=false}label:{Image(systemName:"xmark")}.help("Hide Panel")}.buttonStyle(.plain).padding(.horizontal,18).frame(height:34)
            Rectangle().fill(model.theme.border).frame(height:1)
            if model.panelTab=="Problems"{ProblemsPanel(model:model,store:model.problems)}
            else if model.panelTab=="Terminal" || model.panelTab=="Serial"{TaskTerminalView(model:model)}
            else{OutputTextView(store:model.output,theme:model.theme).frame(maxWidth:.infinity,maxHeight:.infinity)}
            if model.panelTab=="Debug Console"{HStack{Text("›").foregroundStyle(model.theme.accent);TextField("Evaluate expression",text:$evaluation).textFieldStyle(.plain).font(.system(size:12,design:.monospaced)).onSubmit{let expression=evaluation;evaluation="";Task{do{let result=try await model.debugService.evaluate(expression,frameID:model.selectedFrame,context:"repl");model.appendOutput("Debug Console","> \(expression)\n\(result.result)\n")}catch{model.report(error)}}}}.padding(.horizontal,14).frame(height:30).background(model.theme.elevated)}
        }.background(model.theme.background)
    }
}

struct ProblemsPanel: View {
    @ObservedObject var model: WorkspaceModel
    @ObservedObject var store: ProblemsStore
    var body: some View {
        if store.items.isEmpty {HStack{Image(systemName:"checkmark.circle").foregroundStyle(Color(hex:"98c379"));Text("No problems reported").foregroundStyle(model.theme.secondary)}.font(.system(size:12)).frame(maxWidth:.infinity,maxHeight:.infinity)}
        else {ScrollView{LazyVStack(alignment:.leading,spacing:0){ForEach(store.items){item in Button{model.openFile(item.url,position:LSPPosition(line:max(0,item.line-1),character:max(0,item.column-1)))}label:{HStack(alignment:.top,spacing:10){Image(systemName:item.severity==1 ? "xmark.circle":"exclamationmark.triangle").foregroundStyle(item.severity==1 ? Color(hex:"e06c75"):Color(hex:"e5c07b"));Text(item.message).frame(maxWidth:.infinity,alignment:.leading);Text("\(item.url.lastPathComponent):\(item.line)").foregroundStyle(model.theme.secondary);Text(item.source).foregroundStyle(model.theme.secondary).frame(width:60,alignment:.trailing)}.font(.system(size:11)).padding(.horizontal,18).padding(.vertical,7)}.buttonStyle(.plain)}}}}
    }
}

struct OutputTextView: NSViewRepresentable {
    @ObservedObject var store: OutputStore
    var theme: WoodyTheme
    final class Coordinator {var previous="";var channel=""}
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->NSScrollView{let scroll=NSScrollView();scroll.hasVerticalScroller=true;scroll.hasHorizontalScroller=true;scroll.autohidesScrollers=true;let text=NSTextView();text.isEditable=false;text.isRichText=false;text.isSelectable=true;text.usesFindBar=true;text.font=NSFont.monospacedSystemFont(ofSize:11,weight:.regular);text.textContainerInset=NSSize(width:16,height:10);text.minSize=NSSize(width:0,height:0);text.maxSize=NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude);text.isVerticallyResizable=true;text.isHorizontallyResizable=true;text.textContainer?.containerSize=NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude);text.textContainer?.widthTracksTextView=false;scroll.documentView=text;return scroll}
    func updateNSView(_ scroll:NSScrollView,context:Context){guard let text=scroll.documentView as? NSTextView else{return};let new=store.text;let old=context.coordinator.previous;let atEnd=scroll.contentView.bounds.maxY>=text.bounds.maxY-30;text.backgroundColor=NSColor(theme.background);text.textColor=NSColor(theme.foreground);scroll.backgroundColor=NSColor(theme.background);if new != old || context.coordinator.channel != store.channel {if new.hasPrefix(old),context.coordinator.channel==store.channel{let delta=String(new.dropFirst(old.count));text.textStorage?.append(NSAttributedString(string:delta,attributes:[.font:NSFont.monospacedSystemFont(ofSize:11,weight:.regular),.foregroundColor:NSColor(theme.foreground)]))}else{text.string=new};context.coordinator.previous=new;context.coordinator.channel=store.channel;if atEnd{text.scrollToEndOfDocument(nil)}}}
}

struct WorkspaceStatusBar: View {
    @ObservedObject var model: WorkspaceModel
    @ObservedObject var status: EditorStatus
    @ObservedObject var problems: ProblemsStore
    var body: some View {
        HStack(spacing:16){Button{model.languageToolsVisible=true;Task{await model.refreshTools()}}label:{HStack(spacing:6){Circle().fill(status.service.lowercased().contains("not") ? Color.orange:Color(hex:"98c379")).frame(width:5,height:5);Text(status.language=="plaintext" ? "Plain Text":status.language);Text(status.service.contains("not installed") ? "· tool missing":"")}}.buttonStyle(.plain).help(status.service);Button{model.panelTab="Problems";model.panelVisible=true}label:{HStack(spacing:5){Image(systemName:problems.items.isEmpty ? "checkmark":"exclamationmark.circle");Text(problems.items.isEmpty ? "No problems":"\(problems.items.count) problems")}}.buttonStyle(.plain);Text(model.theme.name);if model.taskRunning{Text(model.taskState).foregroundStyle(model.theme.accent)};Spacer();Text(status.detail).lineLimit(1);Text(status.cursor);if let doc=model.activeDocument{Text(doc.encoding);Text(doc.lineEnding)};Button{model.editor.send("split")}label:{Image(systemName:"rectangle.split.2x1")}.buttonStyle(.plain)}.font(.system(size:10)).foregroundStyle(model.theme.secondary).padding(.horizontal,14).frame(height:24).background(model.debugState == .stopped ? Color(hex:"5f4d2a"):model.theme.background)
    }
}

struct CommandPalette: View {
    @ObservedObject var model: WorkspaceModel
    @State private var query=""
    @State private var selection=0
    @FocusState private var focused:Bool
    var matchingCommands:[AppCommand]{Array(model.commands.filter{query.isEmpty || ($0.category+" "+$0.title).localizedCaseInsensitiveContains(query)}.prefix(60))}
    var matchingFiles:[URL]{Array(model.fileIndex.filter{query.isEmpty || $0.path.localizedCaseInsensitiveContains(query)}.prefix(80))}
    var count:Int{model.quickOpen ? matchingFiles.count:matchingCommands.count}
    var body: some View {
        VStack(spacing:0){HStack{Image(systemName:model.quickOpen ? "doc.text.magnifyingglass":"chevron.right").foregroundStyle(model.theme.accent);TextField(model.quickOpen ? "Search files by name…":"Type a command…",text:$query).font(.system(size:15)).textFieldStyle(.plain).focused($focused).onSubmit{choose()}.onChange(of:query){_,_ in selection=0}.onKeyPress(.downArrow){selection=min(max(0,count-1),selection+1);return .handled}.onKeyPress(.upArrow){selection=max(0,selection-1);return .handled};Text("esc").font(.system(size:10)).foregroundStyle(model.theme.secondary)}.padding(16);Rectangle().fill(model.theme.border).frame(height:1)
            ScrollViewReader{proxy in ScrollView{LazyVStack(spacing:0){if model.quickOpen{ForEach(Array(matchingFiles.enumerated()),id:\.element.path){index,url in Button{model.openFile(url);model.paletteVisible=false}label:{HStack{Text(url.lastPathComponent).font(.system(size:12));Spacer();Text(url.path.replacingOccurrences(of:(model.workspace?.path ?? "")+"/",with:"")).font(.system(size:10)).foregroundStyle(model.theme.secondary).lineLimit(1)}.padding(.horizontal,16).frame(height:34).background(index==selection ? model.theme.accent.opacity(0.18):.clear)}.buttonStyle(.plain).id(index)}}else{ForEach(Array(matchingCommands.enumerated()),id:\.element.id){index,command in Button{model.execute(command.id)}label:{HStack(spacing:7){Text(command.category+":").foregroundStyle(model.theme.secondary);Text(command.title);Spacer();Text(command.shortcut).foregroundStyle(model.theme.secondary)}.font(.system(size:12)).padding(.horizontal,16).frame(height:34).background(index==selection ? model.theme.accent.opacity(0.18):.clear)}.buttonStyle(.plain).id(index)}}}}.frame(maxHeight:370).onChange(of:selection){_,index in proxy.scrollTo(index)}}
            HStack{Text(model.quickOpen ? "Files in workspace":"\(count) commands");Spacer();Text("↑↓ Navigate   ↵ Select")}.font(.system(size:10)).foregroundStyle(model.theme.secondary).padding(.horizontal,16).padding(.vertical,9).background(model.theme.background)
        }.background(model.theme.elevated).clipShape(RoundedRectangle(cornerRadius:9)).overlay(RoundedRectangle(cornerRadius:9).stroke(model.theme.border,lineWidth:1)).shadow(color:.black.opacity(0.4),radius:24,y:12).frame(width:660).onAppear{focused=true}
    }
    func choose(){guard count>0 else{return};let index=min(selection,count-1);if model.quickOpen{model.openFile(matchingFiles[index]);model.paletteVisible=false}else{model.execute(matchingCommands[index].id)}}
}

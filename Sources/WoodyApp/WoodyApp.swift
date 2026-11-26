import AppKit
import SwiftUI

@main struct WoodyLauncher {
    static func main() {
        if CommandLine.arguments.contains("--version") { print("Woody 0.1.0"); return }
        let application=NSApplication.shared
        application.setActivationPolicy(.regular)
        let delegate=WoodyAppDelegate()
        application.delegate=delegate
        withExtendedLifetime(delegate){application.run()}
    }
}

@MainActor final class WoodyAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var model: WorkspaceModel!
    var window: NSWindow!
    var allowingClose=false
    var quitting=false
    var pendingFiles:[String]=[]
    var processingFiles=false
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let iconFile = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
           let url = Bundle.main.url(forResource: iconFile, withExtension: nil),
           let icon = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = icon
        }
        model=WorkspaceModel()
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:1440,height:960),styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
        window.title="Woody"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent=true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor=NSColor(model.theme.background)
        window.minSize=NSSize(width:820,height:520)
        window.isReleasedWhenClosed=false
        window.delegate=self
        window.contentView=NSHostingView(rootView:WorkspaceView(model:model))
        window.center()
        if !WorkspaceModel.isAutomated {window.setFrameAutosaveName("Woody.MainWindow")}
        installMenu()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        flushFiles()
    }
    func application(_ sender:NSApplication,openFiles filenames:[String]) {pendingFiles+=filenames;flushFiles();sender.reply(toOpenOrPrint:.success)}
    func flushFiles(){guard model != nil,!processingFiles,!pendingFiles.isEmpty else{return};processingFiles=true;Task{while !model.startupDone{try? await Task.sleep(nanoseconds:20_000_000)};let files=pendingFiles;pendingFiles.removeAll();processingFiles=false;for path in files{model.openFile(URL(fileURLWithPath:path))}}}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{window?.makeKeyAndOrderFront(nil);return true}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{false}
    func windowShouldClose(_ sender:NSWindow)->Bool{
        if allowingClose{return true}
        if model.documents.allSatisfy({!$0.isDirty}){model.persistSession();return true}
        Task{if await model.canCloseWorkspace(){allowingClose=true;sender.performClose(nil);allowingClose=false}}
        return false
    }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply{
        if quitting{return .terminateNow}
        Task{
            let automated=WorkspaceModel.argument("--smoke-report") != nil || WorkspaceModel.argument("--benchmark-report") != nil
            let approved=automated ? true:await model.canCloseWorkspace()
            if approved {
                quitting=true;model.recoveryTimer?.cancel();model.persistSession();model.taskService.cancel();model.standaloneProcess?.cancel();for process in model.pluginProcesses.values{process.cancel()}
                await model.debugService.stop();await model.terminal.shutdown();await model.languages.shutdown();await model.plugins.shutdown();model.editor.shutdown()
                model.recoveryQueue.sync{}
                sender.terminate(nil)
            }
        }
        return .terminateCancel
    }
    @objc func invoke(_ sender:NSMenuItem){if let command=sender.representedObject as? String{model.execute(command)}}
    @objc func undoAction(_ sender:Any?){if model.editor.hasFocus{model.editor.send("command",payload:["id":"woody.editor.undo"])}else{NSApp.keyWindow?.firstResponder?.undoManager?.undo()}}
    @objc func redoAction(_ sender:Any?){if model.editor.hasFocus{model.editor.send("command",payload:["id":"woody.editor.redo"])}else{NSApp.keyWindow?.firstResponder?.undoManager?.redo()}}
    func item(_ title:String,_ command:String,key:String="",modifiers:NSEvent.ModifierFlags = .command)->NSMenuItem{let item=NSMenuItem(title:title,action:#selector(invoke(_:)),keyEquivalent:key);item.target=self;item.representedObject=command;item.keyEquivalentModifierMask=modifiers;return item}
    func menu(_ title:String,items:[NSMenuItem],into parent:NSMenu)->NSMenu{let child=NSMenu(title:title);items.forEach{child.addItem($0)};let container=NSMenuItem();container.title=title;container.submenu=child;parent.addItem(container);return child}
    func installMenu(){
        let main=NSMenu()
        let about=NSMenuItem(title:"About Woody",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        let quit=NSMenuItem(title:"Quit Woody",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        _=menu("Woody",items:[about,.separator(),item("Settings…","woody.settings",key:","),.separator(),quit],into:main)
        _=menu("File",items:[item("New File","woody.file.new",key:"n"),item("Open File…","woody.file.open",key:"o"),item("Open Folder…","woody.workspace.open",key:"O"),.separator(),item("Save","woody.file.save",key:"s"),item("Save As…","woody.file.saveAs",key:"S"),item("Save All","woody.file.saveAll"),.separator(),item("Close File","woody.file.close",key:"w")],into:main)
        let undo=NSMenuItem(title:"Undo",action:#selector(self.undoAction(_:)),keyEquivalent:"z");undo.target=self
        let redo=NSMenuItem(title:"Redo",action:#selector(self.redoAction(_:)),keyEquivalent:"Z");redo.target=self
        let cut=NSMenuItem(title:"Cut",action:#selector(NSText.cut(_:)),keyEquivalent:"x"),copy=NSMenuItem(title:"Copy",action:#selector(NSText.copy(_:)),keyEquivalent:"c"),paste=NSMenuItem(title:"Paste",action:#selector(NSText.paste(_:)),keyEquivalent:"v"),all=NSMenuItem(title:"Select All",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        _=menu("Edit",items:[undo,redo,.separator(),cut,copy,paste,all,.separator(),item("Find / Replace","woody.editor.find",key:"f"),item("Search in Files","woody.search",key:"F"),item("Format Document","woody.editor.format"),item("Rename Symbol…","woody.editor.rename")],into:main)
        _=menu("View",items:[item("Command Palette…","woody.commands.showPalette",key:"P"),item("Quick Open…","woody.files.quickOpen",key:"p"),item("Split Editor","woody.editor.split",key:"\\"),item("Toggle Sidebar","woody.sidebar.toggle"),item("Toggle Bottom Panel","woody.panel.toggle",key:"j"),.separator(),item("Language Tools…","woody.language.tools"),item("Restart Language Services","woody.language.restart")],into:main)
        _=menu("Build",items:[item("Build","woody.build",key:"b"),item("Build and Run","woody.run"),item("Cancel Task","woody.task.cancel"),.separator(),item("Configure Tasks…","woody.workspace.tasks")],into:main)
        _=menu("Debug",items:[item("Start / Continue","woody.debug.start"),item("Pause","woody.debug.pause"),item("Stop","woody.debug.stop"),.separator(),item("Step Over","woody.debug.next"),item("Step Into","woody.debug.stepIn"),item("Step Out","woody.debug.stepOut"),.separator(),item("Debug Configurations…","woody.workspace.launch")],into:main)
        _=menu("ESP-IDF",items:[item("Select SDK…","woody.esp.configure"),item("Flash","woody.esp.flash"),item("Serial Monitor","woody.esp.monitor"),item("Menuconfig","woody.esp.menuconfig")],into:main)
        let windowMenu=menu("Window",items:[NSMenuItem(title:"Minimize",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m"),NSMenuItem(title:"Zoom",action:#selector(NSWindow.performZoom(_:)),keyEquivalent:"")],into:main);NSApp.windowsMenu=windowMenu
        NSApp.mainMenu=main
    }
}

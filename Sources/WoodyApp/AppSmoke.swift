import AppKit
import Carbon
import WoodyCore

extension WorkspaceModel {
    func startSmokeIfRequested() {
        guard let reportPath=Self.argument("--smoke-report"),!smokeStarted,startupDone,editor.isReady else {return}
        smokeStarted=true
        Task {
            var checks:[String:Any]=[:]
            do {
                try await Task.sleep(nanoseconds:300_000_000)
                guard let doc=activeDocument else {throw smokeError("No file is open")}
                let original=doc.text
                let marker="// Woody integration · 中文 🙂\n"
                _=try await editor.call("reveal",payload:["id":doc.id,"offset":0])
                _=try await editor.call("command",payload:["id":"woody.editor.insert","args":["text":marker]])
                try await editor.flush()
                if !doc.text.hasPrefix(marker) {
                    checks["firstEditDocumentID"]=doc.id;checks["firstEditActiveDocumentID"]=activeID
                    checks["firstEditNativeVersion"]=doc.version
                    checks["firstEditNativeMarkerOffset"]=(doc.text as NSString).range(of:marker).location
                    let snapshot=try await editor.snapshotDocument()
                    checks["firstEditRendererID"]=snapshot?["id"]
                    checks["firstEditRendererVersion"]=snapshot?["version"]
                    checks["firstEditRendererMarkerOffset"]=((snapshot?["text"] as? String ?? "") as NSString).range(of:marker).location
                }
                guard doc.text.hasPrefix(marker) else {throw smokeError("CodeMirror increment did not reach the native mirror")}
                checks["utf16IncrementalEdit"]=true
                _=try await editor.call("command",payload:["id":"woody.editor.undo"]);try await editor.flush()
                guard doc.text==original else {throw smokeError("Undo did not restore text")}
                guard !doc.isDirty else {throw smokeError("Undo to saved content left a dirty document")}
                checks["undo"]=true
                try await smokeNativeUnicode(doc,original:original)
                checks["nativeUnicodeInput"]=true
                if ProcessInfo.processInfo.arguments.contains("--smoke-native-ime") {
                    checks.merge(try await smokeNativeInput(doc,original:original)){_,new in new}
                }else{
                    checks["systemChineseIMEVerification"]="manual-required: local synthetic key events returned ASCII with the current input-method state"
                }
                _=try await editor.call("split")
                _=try await editor.call("command",payload:["id":"woody.editor.insert","args":["text":marker]])
                try await editor.flush()
                _=try await editor.call("command",payload:["id":"woody.editor.undo"]);try await editor.flush()
                guard doc.text==original else {throw smokeError("Split pane undo diverged")}
                checks["splitSharedHistory"]=true
                let statistics=try await editor.call("stats") as? [String:Any] ?? [:]
                guard statistics["editorViews"] as? Int==2 else {throw smokeError("Split did not create two editor views")}
                checks["renderStats"]=statistics
                for state in statistics["paneStates"] as? [[String:Any]] ?? [] {
                    guard state["viewLines"] as? Int==state["canonicalLines"] as? Int,state["viewCharacters"] as? Int==state["canonicalCharacters"] as? Int else {throw smokeError("Rendered pane diverged from the document")}
                    guard state["contentLineHeight"] as? String==state["gutterLineHeight"] as? String else {throw smokeError("Line number and content line heights differ: \(state)")}
                }
                _=try await editor.call("split")
                _=try await plugins.execute(command:"woody.quickjs-tools.insertHeader",workspace:root)
                try await editor.flush()
                guard doc.text != original else {throw smokeError("QuickJS command did not edit the document")}
                checks["quickJSPlugin"]=true
                _=try await editor.call("command",payload:["id":"woody.editor.undo"]);try await editor.flush()
                _=try await plugins.execute(command:"woody.go-tools.insertTimestamp",workspace:root)
                try await editor.flush()
                guard doc.text != original else {throw smokeError("Go command did not edit the document")}
                checks["goPlugin"]=true
                _=try await editor.call("command",payload:["id":"woody.editor.undo"]);try await editor.flush()
                try await save(doc)
                guard let url=doc.url,try String(contentsOf:url,encoding:.utf8)==original else {throw smokeError("Save did not persist the current document")}
                checks["save"]=true
                let savedTheme=settings.theme
                let originalWebView=editor.webView
                var light=savedTheme.raw;light["id"]="woody.smoke.light";light["name"]="Woody Smoke Light";light["appearance"]="light"
                var colors=light["editor"] as? [String:String] ?? [:];colors["background"]="#fafafa";colors["foreground"]="#282c34";light["editor"]=colors
                var ui=light["ui"] as? [String:String] ?? [:];ui["window.background"]="#f0f0f0";ui["text.primary"]="#282c34";light["ui"]=ui
                let themeFile=root.appendingPathComponent("smoke-light.json")
                try JSONSerialization.data(withJSONObject:light,options:[.prettyPrinted]).write(to:themeFile)
                try settings.importTheme(themeFile)
                try await editor.flush()
                guard settings.theme.id=="woody.smoke.light",editor.webView===originalWebView,
                      FileManager.default.fileExists(atPath:settings.userDirectory.appendingPathComponent("themes/smoke-light.json").path) else {throw smokeError("Theme import did not install and select the theme")}
                settings.set("appearance.theme",value:savedTheme.id)
                try await editor.flush()
                let after=try await editor.snapshotDocument(doc.id)
                guard after?["text"] as? String==original else {throw smokeError("Theme reconfiguration changed content")}
                checks["themeImportAndHotReload"]=true
                let bindingsURL=settings.userDirectory.appendingPathComponent("keybindings.json")
                let previousBindings=try? Data(contentsOf:bindingsURL)
                defer {if let previousBindings {try? previousBindings.write(to:bindingsURL,options:.atomic)} else {try? FileManager.default.removeItem(at:bindingsURL)}}
                let bindings:[String:Any]=["version":"1","bindings":[["key":"cmd+alt+shift+u","command":"woody.quickjs-tools.insertHeader","when":"workspaceOpen"]]]
                try JSONSerialization.data(withJSONObject:bindings).write(to:bindingsURL,options:.atomic)
                guard let window=editor.webView.window,let shortcut=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.command,.option,.shift],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,characters:"U",charactersIgnoringModifiers:"u",isARepeat:false,keyCode:32) else {throw smokeError("Could not create the local shortcut event")}
                NSApp.postEvent(shortcut,atStart:false)
                let shortcutDeadline=Date().addingTimeInterval(5)
                while doc.text==original && Date()<shortcutDeadline {try await Task.sleep(nanoseconds:30_000_000)}
                try await editor.flush()
                guard doc.text != original else {throw smokeError("The custom native shortcut did not execute the extension command")}
                _=try await editor.call("command",payload:["id":"woody.editor.undo"]);try await editor.flush()
                guard doc.text==original,!doc.isDirty else {throw smokeError("Custom shortcut undo did not restore saved state")}
                checks["customKeybindingLocalEvent"]=true
                let disabled:[String:Any]=["version":"1","bindings":[["key":"cmd+j","command":"woody.panel.toggle","disabled":true]]]
                try JSONSerialization.data(withJSONObject:disabled).write(to:bindingsURL,options:.atomic)
                guard let disabledEvent=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.command],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,characters:"j",charactersIgnoringModifiers:"j",isARepeat:false,keyCode:38) else {throw smokeError("Could not create the disabled shortcut event")}
                let router=KeyboardRouter(model:self),wasPanelVisible=panelVisible
                guard router.handle(disabledEvent)==nil,panelVisible==wasPanelVisible else {throw smokeError("A disabled binding was not consumed")}
                checks["disabledKeybindingConsumed"]=true
                let process=try await pluginHostRequest("host/process/run",params:["executable":"/usr/bin/printf","args":["Woody 中文 🙂"],"context":["rootPath":root.path]]) as? [String:Any]
                checks["extensionProcessResult"]=process
                guard (process?["exitCode"] as? NSNumber)?.intValue==0,process?["stdout"] as? String=="Woody 中文 🙂",pluginProcesses.isEmpty else {throw smokeError("Extension process API did not return Unicode output and release the process")}
                checks["extensionProcessAPI"]=true
                settings.set("editor.lineWrapping",value:true);settings.set("editor.lineWrapping",value:false)
                await languageTail?.value
                if let uri=doc.url {
                    let completions=try await editorRequest("lsp.completion",params:["id":doc.id,"position":["line":8,"character":4]])
                    let count=(completions as? [Any])?.count ?? (completions as? [String:Any])?["items"].flatMap{($0 as? [Any])?.count} ?? 0
                    guard count>0 else {throw smokeError("The App LSP request returned no completions")}
                    checks["appLSPCompletionCount"]=count;checks["languageURI"]=uri.absoluteString
                }
                guard !problems.items.contains(where:{$0.url==doc.url && $0.severity==1}) else {throw smokeError("Rapid edits and undo retained stale language diagnostics before build")}
                checks["rapidUndoDiagnosticsCleared"]=true
                execute("woody.build");await currentRun?.value
                guard taskService.lastResult?.exitCode==0,taskService.lastResult?.executable != nil else {throw smokeError("The App Build action produced no executable")}
                checks["appBuildAction"]=true
                toggleBreakpoint(doc,line:4);execute("woody.debug.start");await currentRun?.value
                let deadline=Date().addingTimeInterval(15)
                while debugService.state != .stopped && Date()<deadline {try await Task.sleep(nanoseconds:50_000_000)}
                guard debugService.state == .stopped else {throw smokeError("The App debugger did not stop at the breakpoint")}
                await refreshDebugFrame()
                let evaluation=try await debugService.evaluate("a + b",frameID:selectedFrame)
                guard evaluation.result.contains("42"),!debugVariables.isEmpty else {throw smokeError("The App debugger did not populate variables / evaluation")}
                checks["appDebugVariables"]=debugVariables.map{["name":$0.name,"value":$0.value]};checks["appDebugEvaluation"]=evaluation.result
                if let path=Self.argument("--smoke-debug-window") {try await Task.sleep(nanoseconds:150_000_000);try captureWindow(path)}
                try await debugService.stepOver()
                try await Task.sleep(nanoseconds:180_000_000)
                let stepped=try await debugService.stackTrace()
                guard stepped.first?.line==5 else {throw smokeError("The App debugger did not step to the next line")}
                checks["appDebugStepLine"]=stepped.first?.line
                try await debugService.continueExecution()
                let exitDeadline=Date().addingTimeInterval(10)
                while debugService.active && Date()<exitDeadline {try await Task.sleep(nanoseconds:50_000_000)}
                guard !debugService.active else {throw smokeError("Debug target did not exit")}
                checks["appDebugAction"]=true
                let providerBuild=try await taskService.run(task:WorkspaceTask(id:"smoke.plugin.build",label:"Extension build",provider:ProviderTask(providerId:"example.native.build")))
                guard let pluginProgram=providerBuild.executable,providerBuild.artifacts.allSatisfy({$0.buildRunId==providerBuild.runID}) else {throw smokeError("The extension build did not publish a current executable")}
                try await debugService.start(configuration:LaunchConfiguration(type:"example.native.debug",program:pluginProgram.path),workspace:root,breakpoints:[doc.url!.path:[4]])
                let providerDeadline=Date().addingTimeInterval(10)
                while debugService.state != .stopped && Date()<providerDeadline {try await Task.sleep(nanoseconds:30_000_000)}
                guard debugService.state == .stopped,let providerFrame=try await debugService.stackTrace().first else {throw smokeError("The extension debug adapter did not reach its breakpoint")}
                let pluginValue=try await debugService.evaluate("a + b",frameID:providerFrame.id)
                guard pluginValue.result.contains("42") else {throw smokeError("The extension debug adapter did not evaluate the real program")}
                try await debugService.stepOver()
                try await Task.sleep(nanoseconds:150_000_000)
                guard try await debugService.stackTrace().first?.line==5 else {throw smokeError("The extension debug adapter did not step")}
                try await debugService.continueExecution()
                let providerExit=Date().addingTimeInterval(10)
                while debugService.active && Date()<providerExit {try await Task.sleep(nanoseconds:30_000_000)}
                guard !debugService.active else {throw smokeError("The extension debug target did not exit")}
                checks["extensionBuildDebugProviders"]=["buildRunId":providerBuild.runID,"program":pluginProgram.path,"evaluation":pluginValue.result,"stepLine":5]
                await languageTail?.value
                try await Task.sleep(nanoseconds:500_000_000)
                checks["finalProblems"]=problems.items.map{["path":$0.url.path,"line":$0.line,"message":$0.message,"severity":$0.severity,"source":$0.source] as [String:Any]}
                guard !problems.items.contains(where:{$0.url==doc.url && $0.severity==1}) else {throw smokeError("Valid restored source retained stale language errors")}
                panelVisible=true;sidebar="files";output.select("Build");appendOutput("Build","Woody app integration checks passed.\nReal CodeMirror → native incremental mirror → file save.\nQuickJS and Go commands executed in their own runtimes.\n")
                try await Task.sleep(nanoseconds:250_000_000)
                if let snapshot=Self.argument("--smoke-snapshot") {try await editor.saveSnapshot(to:URL(fileURLWithPath:snapshot));checks["editorSnapshot"]=snapshot}
                if let path=Self.argument("--smoke-window") {try captureWindow(path);checks["windowSnapshot"]=path}
                checks["resourceBundle"]=Bundle.woodyResources.bundleURL.path
                checks["extensionDirectories"]=plugins.plugins.map(\.directory.path)
                #if !DEBUG
                let bundleRoot=Bundle.main.bundleURL.resolvingSymlinksInPath().path+"/"
                let builtInIDs:Set<String>=["woody.theme","woody.quickjs-tools","woody.go-tools"]
                let builtIns=plugins.plugins.filter{builtInIDs.contains($0.id)}
                guard Bundle.woodyResources.bundleURL.resolvingSymlinksInPath().path.hasPrefix(bundleRoot),builtIns.count==3,
                      builtIns.allSatisfy({$0.directory.resolvingSymlinksInPath().path.hasPrefix(bundleRoot)}) else {throw smokeError("Release resources or bundled extensions resolved outside the App")}
                #endif
                checks["passed"]=true;checks["runtime"]="SwiftUI/AppKit + WKWebView + CodeMirror 6";checks["pluginProcesses"]=plugins.activeProcessIDs
                try JSONSerialization.data(withJSONObject:checks,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:reportPath),options:.atomic)
                print("WOODY_APP_SMOKE_PASS \(reportPath)")
            } catch {
                checks["passed"]=false;checks["error"]=error.localizedDescription
                try? JSONSerialization.data(withJSONObject:checks,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:reportPath),options:.atomic)
                print("WOODY_APP_SMOKE_FAIL \(error.localizedDescription)")
            }
            if !ProcessInfo.processInfo.arguments.contains("--keep-open") {NSApp.terminate(nil)}
        }
    }
    private func smokeNativeInput(_ doc:DocumentBuffer,original:String) async throws -> [String:Any] {
        guard let window=editor.webView.window else {throw smokeError("No native editor window")}
        window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true);window.makeFirstResponder(editor.webView)
        editor.send("focus");try await editor.flush();try await Task.sleep(nanoseconds:150_000_000)
        guard editor.hasFocus,let input=window.firstResponder as? NSTextInputClient else {throw smokeError("The editor did not expose a focused native input client")}
        guard let previous=TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {throw smokeError("No system input-method session is available to this process")}
        guard let sourceList=TISCreateInputSourceList(nil,false)?.takeRetainedValue() else {throw smokeError("The system input-source list is unavailable")}
        let sources=sourceList as! [TISInputSource]
        func sourceID(_ source:TISInputSource)->String {guard let value=TISGetInputSourceProperty(source,kTISPropertyInputSourceID) else{return ""};return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String}
        let supported=["com.apple.inputmethod.SCIM.ITABC","im.rime.inputmethod.Squirrel.Hans"]
        guard let chinese=sources.first(where:{supported.contains(sourceID($0))}),TISSelectInputSource(chinese)==noErr else {throw smokeError("No enabled Chinese input source is available for the IME check")}
        defer {_=TISSelectInputSource(previous)}
        try await Task.sleep(nanoseconds:200_000_000)
        // Dispatch ordinary key events through this App's event loop and the
        // enabled Chinese IME, rather than fabricating DOM composition. A short
        // code accommodates the user's Rime schema and candidate preferences.
        for (text,code):(String,UInt16) in [("n",45),("i",34),(" ",49)] {
            guard let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code) else {throw smokeError("Cannot create the Pinyin key event")}
            NSApp.postEvent(event,atStart:false);try await Task.sleep(nanoseconds:90_000_000)
        }
        try await Task.sleep(nanoseconds:150_000_000);try await editor.flush()
        guard doc.text.hasSuffix(original) else {throw smokeError("Chinese IME changed the original document")}
        let committed=String(doc.text.dropLast(original.count))
        guard committed.range(of:"\\p{Han}",options:.regularExpression) != nil,!committed.unicodeScalars.contains(where:{$0.isASCII && CharacterSet.letters.contains($0)}) else {throw smokeError("The enabled IME did not commit Chinese: \(committed)")}
        _=try await editor.call("command",payload:["id":"woody.editor.undo"]);try await editor.flush()
        guard doc.text==original else {throw smokeError("Pinyin composition did not undo as one edit")}
        guard TISSelectInputSource(previous)==noErr else {throw smokeError("Could not restore the previous input source")}
        return ["systemChineseIMECommit":true,"imeUndoSingleGroup":true,"nativeInputResponder":String(describing:type(of:input)),"inputMethod":sourceID(chinese),"imeCommittedText":committed,"previousInputSourceRestored":true,"inputEventScope":"Local App key events through the enabled system IME"]
    }
    private func smokeNativeUnicode(_ doc:DocumentBuffer,original:String) async throws {
        guard let window=editor.webView.window else {throw smokeError("No native editor window")}
        window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true);window.makeFirstResponder(editor.webView)
        _=try await editor.call("reveal",payload:["id":doc.id,"offset":0]);try await Task.sleep(nanoseconds:100_000_000)
        guard editor.hasFocus,let input=window.firstResponder as? NSTextInputClient else {throw smokeError("No focused native input client")}
        let unicode="中文🙂e\u{301}"
        input.insertText(unicode,replacementRange:NSRange(location:NSNotFound,length:0))
        try await Task.sleep(nanoseconds:100_000_000);try await editor.flush()
        guard doc.text==unicode+original else {throw smokeError("Native Unicode input did not reach the document mirror")}
        _=try await editor.call("command",payload:["id":"woody.editor.undo"]);try await editor.flush()
        guard doc.text==original else {throw smokeError("Native Unicode input did not undo")}
    }
    private func smokeError(_ message:String)->NSError{NSError(domain:"WoodySmoke",code:1,userInfo:[NSLocalizedDescriptionKey:message])}
    private func captureWindow(_ path:String) throws {if let view=editor.webView.window?.contentView,let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds){view.cacheDisplay(in:view.bounds,to:bitmap);if let data=bitmap.representation(using:.png,properties:[:]){try data.write(to:URL(fileURLWithPath:path))}}}
}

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
                if ProcessInfo.processInfo.arguments.contains("--smoke-markdown-only") {
                    try await smokeMarkdown(doc, output: URL(fileURLWithPath: reportPath).deletingLastPathComponent())
                    checks = ["passed": true, "markdownPreview": true]
                    try JSONSerialization.data(withJSONObject: checks).write(to: URL(fileURLWithPath: reportPath), options: .atomic)
                    if !ProcessInfo.processInfo.arguments.contains("--keep-open") { NSApp.terminate(nil) }
                    return
                }
                try await smokeLineJump(doc)
                checks["lineJumpPopover"] = true
                try await smokeWorkbenchSingleClicks(doc,checks:&checks)
                try await smokeFileIconResources()
                checks["bundledFileIcons"]=true
                try await smokeApplicationMenuAndSettings()
                checks["languageToolsInSettings"]=true
                try await smokeExtensionsSettings()
                checks["extensionsInSettings"]=true
                if ProcessInfo.processInfo.arguments.contains("--smoke-workbench-only") {
                    try await smokeBuildToolbar()
                    checks["buildTaskMenuAndButton"]=true
                    try await smokePluginBars(doc)
                    checks["quickJSAndGoBarItems"]=true
                    try await smokeNestedWorkbenchFileClicks(doc,checks:&checks)
                    try await smokeSyntaxHighlighting(doc,checks:&checks)
                    checks["passed"]=true;checks["scope"]="Workbench interactions and syntax highlighting"
                    try JSONSerialization.data(withJSONObject:checks,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:reportPath),options:.atomic)
                    print("WOODY_APP_SMOKE_PASS \(reportPath)")
                    if !ProcessInfo.processInfo.arguments.contains("--keep-open") {NSApp.terminate(nil)}
                    return
                }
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
                try await smokeWebWorkbench(doc,original:original,reportPath:reportPath,checks:&checks)
                let retiredTaskOutput=taskService.onTaskOutput
                guard !problems.items.contains(where:{$0.url==doc.url && $0.severity==1}) else {throw smokeError("Rapid edits and undo retained stale language diagnostics before build")}
                checks["rapidUndoDiagnosticsCleared"]=true
                execute("woody.build");await currentRun?.value
                guard taskService.lastResult?.exitCode==0,taskService.lastResult?.executable != nil else {throw smokeError("The App Build action produced no executable")}
                checks["appBuildAction"]=true
                try await smokeNestedWorkbenchFileClicks(doc,checks:&checks)
                try await smokeSyntaxHighlighting(doc,checks:&checks)
                try await smokeClickBreakpoint(doc,line:4)
                try await smokeWait("Native breakpoint before debug") {self.breakpoints[url.path]==[4]}
                guard editor.hasFocus,let debugKey=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,characters:String(UnicodeScalar(UInt32(NSF5FunctionKey))!),charactersIgnoringModifiers:String(UnicodeScalar(UInt32(NSF5FunctionKey))!),isARepeat:false,keyCode:96) else {throw smokeError("Could not post F5 to the focused editor")}
                NSApp.postEvent(debugKey,atStart:false)
                let deadline=Date().addingTimeInterval(15)
                while debugService.state != .stopped && Date()<deadline {try await Task.sleep(nanoseconds:50_000_000)}
                guard debugService.state == .stopped else {throw smokeError("The App debugger did not stop at the breakpoint")}
                checks["nativeF5AndDOMBreakpoint"]=true
                await refreshDebugFrame()
                let evaluation=try await debugService.evaluate("a + b",frameID:selectedFrame)
                guard evaluation.result.contains("42"),!debugVariables.isEmpty else {throw smokeError("The App debugger did not populate variables / evaluation")}
                checks["appDebugVariables"]=debugVariables.map{["name":$0.name,"value":$0.value]};checks["appDebugEvaluation"]=evaluation.result
                var debugDOM=[String:Any]()
                do {
                    try await smokeWait("Paused debugger Web metadata, verified breakpoint and execution line") {
                        debugDOM=try await self.smokeDOM(#"""
                        const variables=[...document.querySelectorAll('#wb-debug-variables .wb-variable-row')].map(row=>({name:row.querySelector('.wb-variable-name')?.textContent.trim(),value:row.querySelector('.wb-variable-value')?.textContent.trim()}));
                        const executionLines=[...document.querySelectorAll('#editors .execution-line')].map(el=>el.textContent);
                        const markers=[...document.querySelectorAll('#editors [data-breakpoint-line="4"]')].map(el=>({line:Number(el.dataset.breakpointLine),state:el.dataset.state,title:el.title}));
                        return {state:document.querySelector('#wb-debug-state')?.textContent.trim(),variables,variablesText:document.querySelector('#wb-debug-variables')?.textContent,framesText:document.querySelector('#wb-debug-frames')?.textContent,executionLines,markers,documentVisibility:document.visibilityState,correctExecution:executionLines.some(text=>/\bresult\s*=\s*a\s*\+\s*b\b/.test(text)),verifiedLine4:markers.some(marker=>marker.state==='verified')};
                        """#) as? [String:Any] ?? [:]
                        let variables=debugDOM["variables"] as? [[String:String]] ?? []
                        return debugDOM["state"] as? String=="Paused" && variables.contains(where:{$0["name"]=="a" && $0["value"]=="19"}) && variables.contains(where:{$0["name"]=="b" && $0["value"]=="23"}) && debugDOM["correctExecution"] as? Bool==true && debugDOM["verifiedLine4"] as? Bool==true
                    }
                    checks["debugWorkbenchDOM"]=debugDOM
                    let debugImage=URL(fileURLWithPath:reportPath).deletingLastPathComponent().appendingPathComponent("debug-editor.png")
                    try await editor.saveSnapshot(to:debugImage);checks["debugEditorSnapshot"]=debugImage.path
                } catch {
                    checks["debugWorkbenchDOM"]=debugDOM
                    checks["debugModelState"]=debugState.rawValue;checks["debugCoreState"]=debugService.state.rawValue
                    throw error
                }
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
                let shellAfterDebug=try await smokeShellSnapshot()["text"] as? String ?? ""
                guard !shellAfterDebug.contains("Woody native fixture: 42"),!shellAfterDebug.contains("Target exited:"),!shellAfterDebug.contains("Build native fixture completed") else {throw smokeError("Build or debugger output leaked into the interactive shell")}
                checks["actualBuildDebugShellIsolation"]=true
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
                try await smokeWorkspaceTerminalReset(retiredTaskOutput,reportPath:reportPath,checks:&checks)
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
    private func smokeWait(_ description:String,timeout:TimeInterval=8,_ condition:@MainActor () async throws -> Bool) async throws {
        let deadline=Date().addingTimeInterval(timeout)
        while true {
            if try await condition() {return}
            guard Date()<deadline else {throw smokeError("Timed out: \(description)")}
            try await Task.sleep(nanoseconds:40_000_000)
        }
    }
    private func smokeDOM(_ script:String,arguments:[String:Any]=[:]) async throws -> Any? {
        do {
            return try await editor.webView.callAsyncJavaScript(script,arguments:arguments,in:nil,contentWorld:.page)
        } catch let error as NSError {
            if let message = error.userInfo["WKJavaScriptExceptionMessage"] as? String {
                throw smokeError(message)
            }
            throw error
        }
    }
    private func smokeNativeWorkbenchClick(_ selector:String,focusEditor:Bool=true) async throws -> [String:Any] {
        guard let window=editor.webView.window else {throw smokeError("No native workbench window")}
        window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        if focusEditor {_=try await editor.call("focus")}
        try await Task.sleep(nanoseconds:100_000_000)
        let geometry=try await smokeDOM(#"""
        const target=document.querySelector(selector);
        if(!target)throw Error('Missing click target '+selector);
        target.scrollIntoView({block:'nearest',inline:'nearest'});
        const events=[],controller=new AbortController();
        for(const type of ['pointerdown','pointermove','mousedown','pointerup','mouseup','click'])document.addEventListener(type,event=>events.push({type,x:event.clientX,y:event.clientY,buttons:event.buttons,target:event.target.closest('[data-file],[data-close-document],[data-document]')?.outerHTML.slice(0,300)||event.target.id||event.target.tagName}),{capture:true,signal:controller.signal});
        window.__woodyClickSmoke={target,events,controller};
        const r=target.getBoundingClientRect();return {x:r.left+r.width/2,y:r.top+r.height/2};
        """#,arguments:["selector":selector]) as? [String:Any] ?? [:]
        guard let x=(geometry["x"] as? NSNumber)?.doubleValue,let y=(geometry["y"] as? NSNumber)?.doubleValue else {throw smokeError("Missing click target geometry")}
        let view=editor.webView!,point=view.convert(NSPoint(x:x,y:view.isFlipped ? y:view.bounds.height-y),to:nil)
        func event(_ type:NSEvent.EventType) throws -> NSEvent {
            guard let event=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1:0) else {throw smokeError("Cannot create native workbench click")}
            return event
        }
        window.sendEvent(try event(.leftMouseDown))
        // Let the focus update cross the native bridge before releasing the mouse.
        try await Task.sleep(nanoseconds:150_000_000)
        let held=try await smokeDOM(#"""
        const probe=window.__woodyClickSmoke;
        return {targetPreserved:probe.target.isConnected&&probe.target===document.querySelector(selector),events:probe.events.slice()};
        """#,arguments:["selector":selector]) as? [String:Any] ?? [:]
        window.sendEvent(try event(.leftMouseUp))
        try await Task.sleep(nanoseconds:100_000_000)
        let completed=try await smokeDOM(#"""
        const probe=window.__woodyClickSmoke;probe.controller.abort();delete window.__woodyClickSmoke;
        return {events:probe.events,clickCount:probe.events.filter(e=>e.type==='click').length};
        """#) as? [String:Any] ?? [:]
        return held.merging(completed){_,new in new}
    }
    private func smokeBuildToolbar() async throws {
        guard let initial = tasks.first(where: { $0.id == selectedTask }),
              let alternate = tasks.first(where: { $0.providerTask?.action == "configure" && $0.id != initial.id }) else {
            throw smokeError("Missing native fixture build tasks")
        }
        guard let window = editor.webView.window else { throw smokeError("No workbench window") }
        let frame = window.frame
        var narrow = frame
        narrow.size.width = window.minSize.width
        window.setFrame(narrow, display: true)
        defer { window.setFrame(frame, display: true) }
        try await smokeWait("Workspace actions and window drag area at minimum width") {
            try await self.smokeDOM("""
                const bounds = id => document.getElementById(id).getBoundingClientRect();
                const project = bounds('wb-project-button'), build = bounds('wb-build-group'), debug = bounds('wb-debug-group');
                const gap = (project.right + build.left) / 2;
                return Math.abs(innerWidth - width) <= 1 && project.right < build.left && build.right <= debug.left
                  && debug.right <= innerWidth && document.elementFromPoint(gap, project.top + project.height/2)?.id === 'wb-toolbar';
                """, arguments: ["width": window.minSize.width]) as? Bool == true
        }
        for (current, next, label) in [(initial, alternate, alternate.label), (alternate, initial, "Build")] {
            _ = try await smokeDOM("""
                const trigger = document.getElementById('wb-task-button');
                trigger.focus();
                trigger.dispatchEvent(new KeyboardEvent('keydown', {key: 'ArrowDown', bubbles: true}));
                const menu = document.querySelector('#wb-menu:not([hidden])');
                if (menu?.querySelector('[aria-checked=true] .wb-menu-label')?.textContent !== current) throw Error('Selected build task is missing');
                const target = [...menu.querySelectorAll('[role=menuitemradio]')].find(item => item.title === next);
                if (!target) throw Error('Build task is missing: ' + next);
                target.click();
                if (!menu.hidden || document.activeElement !== trigger) throw Error('Build menu did not return keyboard focus');
                """, arguments: ["current": current.label, "next": next.label])
            try await smokeWait("Toolbar reflects selected task") {
                guard self.selectedTask == next.id else { return false }
                return try await self.smokeDOM("""
                    const button = document.getElementById('wb-build-button');
                    return button.textContent.trim() === label && button.title.includes(task);
                    """, arguments: ["label": label, "task": next.label]) as? Bool == true
            }
        }
        guard currentRun == nil else { throw smokeError("Choosing a task started it") }
        _ = try await smokeNativeWorkbenchClick("#wb-build-button")
        try await smokeWait("Build button starts selected task") { self.currentRun != nil }
        await currentRun?.value
        guard taskService.lastResult?.exitCode == 0 else { throw smokeError("Workbench fixture build failed") }
    }
    private func smokePluginBars(_ doc: DocumentBuffer) async throws {
        let toolbar = #"button[data-key='["example.native","check-compiler"]']"#
        let version = #"span[data-key='["example.native","compiler-version"]']"#
        let count = #"button[data-key='["example.workspace-count","file-count"]']"#
        let selectors = ["toolbar": toolbar, "version": version, "count": count]
        activate(doc)
        try await smokeWait("Declarative plugin actions in both bars") {
            try await self.smokeDOM("""
                return !!document.querySelector('[data-bar=toolbar][data-align=right] ' + toolbar)
                  && !!document.querySelector('[data-bar=statusBar][data-align=right] ' + count)
                  && !document.querySelector(version);
                """, arguments: selectors) as? Bool == true
        }
        _ = try await smokeNativeWorkbenchClick(toolbar)
        try await smokeWait("QuickJS publishes its compiler version") {
            try await self.smokeDOM("""
                const item = document.querySelector('[data-bar=statusBar][data-align=left] ' + version);
                return !!item && item.textContent.startsWith('Clang ') && item.title.includes('/clang');
                """, arguments: selectors) as? Bool == true
        }
        _ = try await smokeNativeWorkbenchClick(count)
        try await smokeWait("Go updates its clickable status item") {
            try await self.smokeDOM("""
                const item = document.querySelector(count);
                return !!item && /^[0-9]+ files?$/.test(item.textContent.trim()) && item.title.includes('Click to recount');
                """, arguments: selectors) as? Bool == true
        }
        let other = root.appendingPathComponent("CMakeLists.txt")
        openFile(other)
        try await smokeWait("Conditional compiler items follow the active document") {
            try await self.smokeDOM("""
                return !document.querySelector(toolbar) && !document.querySelector(version) && !!document.querySelector(count);
                """, arguments: selectors) as? Bool == true
        }
        activate(doc)
        await plugins.setEnabled(false, id: "example.native")
        do {
            try await smokeWait("Disabled extension leaves both bars") {
                try await self.smokeDOM("""
                    return !document.querySelector(toolbar) && !document.querySelector(version) && !!document.querySelector(count);
                    """, arguments: selectors) as? Bool == true
            }
        } catch {
            await plugins.setEnabled(true, id: "example.native")
            throw error
        }
        await plugins.setEnabled(true, id: "example.native")
        try await smokeWait("Re-enabled extension restores its manifest defaults") {
            try await self.smokeDOM("""
                return !!document.querySelector(toolbar) && !document.querySelector(version);
                """, arguments: selectors) as? Bool == true
        }
        let details = try await smokeDOM("""
            const menu = document.getElementById('wb-menu'), trigger = document.getElementById('wb-status-details');
            const cursor = document.getElementById('wb-status-cursor');
            const iconRect = trigger.getBoundingClientRect(), rail = document.getElementById('wb-activitybar').getBoundingClientRect();
            const dismiss = () => document.activeElement.dispatchEvent(new KeyboardEvent('keydown', {key:'Escape',bubbles:true}));
            const pinnedLeft = getComputedStyle(trigger).opacity === '1' && trigger.querySelector('svg') &&
                Math.abs(iconRect.left + iconRect.width/2 - (rail.left + rail.width/2)) < 1;
            trigger.click();
            const leftMenu = menu.getBoundingClientRect();
            const opensLeft = !menu.hidden && Math.abs(leftMenu.left - iconRect.left) < 1 && leftMenu.bottom <= iconRect.top;
            dismiss();
            if (!pinnedLeft || !opensLeft || document.activeElement !== trigger) return false;
            cursor.focus();
            const handled = !cursor.dispatchEvent(new MouseEvent('contextmenu', {button:2,bubbles:true,cancelable:true}));
            const facts = document.getElementById('wb-file-facts'), rightMenu = menu.getBoundingClientRect(), position = cursor.getBoundingClientRect();
            const visible = handled && !menu.hidden && rightMenu.bottom <= position.top && rightMenu.right >= position.left
              && facts?.textContent.includes('C source') && facts.textContent.includes('UTF-8 · LF')
              && document.getElementById('wb-status-format').hidden;
            dismiss();
            return visible && menu.hidden && document.activeElement === cursor;
            """) as? Bool
        guard details == true else { throw smokeError("File details did not open above the left icon or the cursor position and restore focus") }
    }

    private func smokeLineJump(_ doc: DocumentBuffer) async throws {
        guard let window = editor.webView.window, let shortcut = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .control, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\u{7}", charactersIgnoringModifiers: "g", isARepeat: false, keyCode: 5
        ) else { throw smokeError("Cannot create the Go to Line shortcut") }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(editor.webView)
        _ = try await editor.call("focus")
        try await smokeWait("Editor focus before Go to Line") { self.editor.hasFocus }
        NSApp.postEvent(shortcut, atStart: false)
        try await smokeWait("Control-G focuses the floating line field") {
            try await self.smokeDOM("return !!document.querySelector('.cm-goto-line:popover-open input:focus')") as? Bool == true
        }
        let placed = try await smokeDOM("""
            const input = document.activeElement, rect = input.closest('[popover]').getBoundingClientRect();
            const footer = document.getElementById('wb-statusbar').getBoundingClientRect();
            input.value = '2';
            input.form.requestSubmit();
            return rect.bottom <= footer.top && rect.right > footer.right - 24 && rect.width < 300;
            """) as? Bool
        guard placed == true else { throw smokeError("Go to Line was not anchored above the status bar") }
        try await smokeWait("Go to Line moves the caret and returns focus") {
            try await self.smokeDOM(#"""
                const state = window.woody.snapshot();
                return !document.querySelector('.cm-goto-line') && document.activeElement.matches('.cm-content') &&
                    state.selection.anchor === state.text.indexOf('\n') + 1;
                """#) as? Bool == true
        }
        _ = try await editor.call("reveal", payload: ["id": doc.id, "offset": 0])
    }

    private func smokeWorkbenchSingleClicks(_ doc:DocumentBuffer,checks:inout [String:Any]) async throws {
        let otherURL=root.appendingPathComponent("CMakeLists.txt").resolvingSymlinksInPath()
        sidebar="files";sidebarVisible=true;scheduleWorkbenchUpdate()
        let fileSelector="[data-file$=\"/CMakeLists.txt\"]"
        do {try await smokeWait("Workbench file click target") {try await self.smokeDOM("return !!document.querySelector(selector)",arguments:["selector":fileSelector]) as? Bool==true}}
        catch {
            checks["singleClickSetup"]=["root":root.path,"nativeFiles":rootItems.map{ $0.url.path },"webFiles":try await smokeDOM("return [...document.querySelectorAll('[data-file]')].map(e=>e.dataset.file)") as Any]
            throw error
        }
        let centeredIcons = try await smokeDOM("""
            const rail = document.getElementById('wb-activitybar');
            const files = rail.querySelector('[data-sidebar="files"]'), search = rail.querySelector('[data-sidebar="search"]');
            const centered = () => Array.from(rail.querySelectorAll('button')).every(button => {
                const hit = button.getBoundingClientRect(), icon = button.querySelector('svg').getBoundingClientRect();
                return Math.abs(icon.left + icon.width / 2 - (hit.left + hit.width / 2)) < 0.5 &&
                       Math.abs(icon.top + icon.height / 2 - (hit.top + hit.height / 2)) < 0.5;
            });
            const initial = centered();
            search.click();
            const switched = search.getAttribute('aria-pressed') === 'true' && centered();
            files.click();
            return initial && switched && files.getAttribute('aria-pressed') === 'true' && centered();
            """) as? Bool
        guard centeredIcons == true else { throw smokeError("Activity icons shifted when switching sidebar views") }
        checks["activityIconsCentered"] = true
        let stable=try await smokeDOM(#"""
        await window.woody.receive({kind:'workbench',payload:snapshot});
        const selectors=['[data-file$="/CMakeLists.txt"]','[data-document]','#wb-project-button > span'];
        const targets=selectors.map(selector=>document.querySelector(selector));
        function reorder(value){return Array.isArray(value)?value.map(reorder):value&&typeof value==='object'?Object.fromEntries(Object.entries(value).reverse().map(([key,item])=>[key,reorder(item)])):value;}
        await window.woody.receive({kind:'workbench',payload:reorder(snapshot)});
        return Object.fromEntries(selectors.map((selector,index)=>[selector,!!targets[index]&&targets[index]===document.querySelector(selector)]));
        """#,arguments:["snapshot":workbenchSnapshot()]) as? [String:Bool] ?? [:]
        checks["stableWorkbenchSnapshots"]=stable
        guard stable.count==3,stable.values.allSatisfy({$0}) else {throw smokeError("Equivalent workbench snapshots replaced interactive elements: \(stable)")}
        let opened=try await smokeNativeWorkbenchClick(fileSelector)
        checks["singleClickOpenFile"]=opened
        guard opened["targetPreserved"] as? Bool==true,opened["clickCount"] as? Int==1 else {throw smokeError("File click target was replaced between mouse down and mouse up: \(opened)")}
        try await smokeWait("Single click opens the file") {self.activeDocument?.url==otherURL}
        guard let other=activeDocument else {throw smokeError("Single file click did not open a document")}
        let activated=try await smokeNativeWorkbenchClick("[data-document=\"\(doc.id)\"] .wb-tab-label")
        checks["singleClickActivateTab"]=activated
        guard activated["targetPreserved"] as? Bool==true,activated["clickCount"] as? Int==1 else {throw smokeError("Tab activation lost its first click: \(activated)")}
        try await smokeWait("Single click activates the tab") {
            guard self.activeID == doc.id else { return false }
            return try await self.smokeDOM("return document.querySelector('#wb-document-tabs [aria-selected=true]')?.dataset.document === id",
                                           arguments: ["id": doc.id]) as? Bool == true
        }
        for (edge, order) in [("before", [other.id, doc.id]), ("after", [doc.id, other.id])] {
            try await smokeTabDrag(other.id, onto:doc.id, edge:edge)
            try await smokeWait("Tab drop \(edge) updates native and rendered order") {
                guard self.documents.map(\.id) == order, self.activeID == doc.id else { return false }
                return try await self.smokeDOM("return [...document.querySelectorAll('#wb-document-tabs [data-document]')].map(tab=>tab.dataset.document)") as? [String] == order
            }
        }
        checks["tabDragReordering"]=true
        let closed=try await smokeNativeWorkbenchClick("[data-close-document=\"\(other.id)\"]")
        checks["singleClickCloseInactiveTab"]=closed
        guard closed["targetPreserved"] as? Bool==true,closed["clickCount"] as? Int==1 else {throw smokeError("Tab close lost its first click: \(closed)")}
        try await smokeWait("Single click closes the inactive tab") {!self.documents.contains{$0.id==other.id} && self.activeID==doc.id}
        _=try await smokeNativeWorkbenchClick(fileSelector)
        try await smokeWait("Single click reopens the file") {self.activeDocument?.url==otherURL}
        guard let reopened=activeDocument else {throw smokeError("File did not reopen")}
        let closedActive=try await smokeNativeWorkbenchClick("[data-close-document=\"\(reopened.id)\"]")
        checks["singleClickCloseActiveTab"]=closedActive
        guard closedActive["targetPreserved"] as? Bool==true,closedActive["clickCount"] as? Int==1 else {throw smokeError("Active tab close lost its first click: \(closedActive)")}
        try await smokeWait("Single click closes the active tab") {!self.documents.contains{$0.id==reopened.id} && self.activeID==doc.id}
    }
    private func smokeTabDrag(_ id:String, onto targetID:String, edge:String) async throws {
        guard let window=editor.webView.window else {throw smokeError("No native workbench window")}
        let coordinates = try await smokeDOM(#"""
        const tabs = [...document.querySelectorAll('#wb-document-tabs [data-document]')];
        const source = tabs.find(tab => tab.dataset.document === id)?.querySelector('.wb-tab-label');
        const target = tabs.find(tab => tab.dataset.document === targetID);
        if (!source || !target) throw Error('Missing tab drag targets');
        const start = source.getBoundingClientRect(), end = target.getBoundingClientRect();
        delete window.__woodyTabPointer;
        document.addEventListener('pointerdown', event => {
          if (event.target.closest('[data-document]')?.dataset.document === id) window.__woodyTabPointer = event.pointerId;
        }, {once: true, capture: true});
        return [start.left + start.width / 2, edge === 'before' ? end.left + 12 : end.right - 12, end.top + end.height / 2];
        """#, arguments:["id":id, "targetID":targetID, "edge":edge]) as? [Double] ?? []
        guard coordinates.count == 3 else {throw smokeError("Missing tab drag geometry")}
        let view = editor.webView!
        let y = view.isFlipped ? coordinates[2] : view.bounds.height - coordinates[2]
        func send(_ type:NSEvent.EventType, x:Double) throws {
            let point = view.convert(NSPoint(x:x,y:y),to:nil)
            guard let event = NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseUp ? 0:1) else {throw smokeError("Cannot create native tab drag")}
            window.sendEvent(event)
        }
        try send(.leftMouseDown,x:coordinates[0])
        defer { try? send(.leftMouseUp,x:coordinates[1]) }
        try await smokeWait("Native pointer down on the source tab") {
            try await self.smokeDOM("return window.__woodyTabPointer !== undefined") as? Bool == true
        }
        // Window-local NSEvents leave the system button mask clear. Supply the
        // held-button move for the pointer that WebKit received on mouse down.
        _ = try await smokeDOM(#"""
        const pointerId = window.__woodyTabPointer;
        delete window.__woodyTabPointer;
        if (pointerId === undefined) throw Error('Missing native tab pointer down');
        document.elementFromPoint(x,y).dispatchEvent(new PointerEvent('pointermove', {
          pointerId, pointerType:'mouse', isPrimary:true, buttons:1, clientX:x, clientY:y, bubbles:true
        }));
        """#,arguments:["x":coordinates[1],"y":coordinates[2]])
        try await smokeWait("Tab drag shows insertion marker \(edge)",timeout:2) {
            try await self.smokeDOM(#"""
            const marker = document.querySelector('#wb-document-tabs.is-reordering [data-drop-edge]');
            return marker?.dataset.document === targetID && marker.dataset.dropEdge === edge;
            """#,arguments:["targetID":targetID,"edge":edge]) as? Bool == true
        }
    }
    private func smokeApplicationMenuAndSettings() async throws {
        guard let main = NSApp.mainMenu, main.item(withTitle: "ESP-IDF") == nil,
              let appMenu = main.items.first?.submenu,
              let index = appMenu.items.firstIndex(where: { $0.representedObject as? String == "woody.settings" }),
              appMenu.items[index].keyEquivalent == ",", appMenu.items[index].keyEquivalentModifierMask == .command,
              let window = editor.webView.window else { throw smokeError("Unexpected application menu or Settings shortcut") }
        execute("woody.commands.showPalette")
        try await smokeWait("ESP-IDF actions are searchable from the command palette") {
            try await self.smokeDOM("""
                if (document.getElementById('wb-palette-backdrop').hidden) return false;
                const input = document.getElementById('wb-palette-input');
                input.value = 'ESP-IDF';
                input.dispatchEvent(new Event('input', {bubbles:true}));
                const results = document.getElementById('wb-palette-results').textContent;
                return ['Select ESP-IDF SDK…', 'Flash Selected Device', 'Start Serial Monitor', 'Open Menuconfig']
                    .every(title => results.includes(title));
                """) as? Bool == true
        }
        await handleWorkbenchAction("closePalette", [:])
        window.orderOut(nil)
        appMenu.performActionForItem(at: index)
        try await smokeWait("Woody Settings opens the workspace window") {
            guard window.isVisible, self.settingsVisible, self.settingsTab == "editor" else { return false }
            return try await self.smokeDOM("""
                return !document.querySelector('#wb-settings-backdrop').hidden &&
                    !document.querySelector('#wb-activitybar [data-action="woody.settings"]');
                """) as? Bool == true
        }
        _ = try await smokeNativeWorkbenchClick("#wb-settings-tabs [data-settings-tab='tools']",focusEditor:false)
        func toolsVisible() async throws -> Bool {
            guard settingsVisible, settingsTab == "tools" else { return false }
            return try await smokeDOM(#"""
            const settings = document.querySelector('#wb-settings-backdrop:not([hidden])');
            const path = settings?.querySelector('[data-setting="languageServers.clangd.path"]');
            const row = path?.closest('.wb-language-tool');
            return !!row?.querySelector('.wb-tool-description')?.textContent.trim()
              && !!row.querySelector('[data-tool-choose="clangd"]')
              && !!settings.querySelector('[data-action="woody.language.restart"]');
            """#) as? Bool == true
        }
        try await smokeWait("Language tools render inside Settings",toolsVisible)
        _ = try await smokeNativeWorkbenchClick("#wb-settings-tabs [data-settings-tab='editor']",focusEditor:false)
        try await smokeWait("Settings returns to Editor") { self.settingsTab == "editor" }
        await handleWorkbenchAction("closeSettings",[:])
        execute("woody.language.tools")
        try await smokeWait("Language Tools command opens the Tools settings",toolsVisible)
        await handleWorkbenchAction("closeSettings",[:])
    }
    private func smokeExtensionsSettings() async throws {
        let previousPanel = (panelTab, panelVisible)
        defer { setWorkbenchPanel(previousPanel.0, visible: previousPanel.1) }
        guard let window = editor.webView.window, let shortcut = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: ",", charactersIgnoringModifiers: ",", isARepeat: false, keyCode: 43
        ) else { throw smokeError("Cannot create the Settings shortcut") }
        NSApp.postEvent(shortcut, atStart: false)
        try await smokeWait("Settings offers extension management") {
            guard self.settingsVisible else { return false }
            return try await self.smokeDOM(#"""
            return !!document.querySelector('#wb-settings-backdrop:not([hidden]) [data-settings-tab="extensions"]');
            """#) as? Bool == true
        }
        _ = try await smokeDOM(#"""
        document.querySelector('[data-settings-tab="extensions"]').click();
        """#)
        try await smokeWait("Installed extensions appear inside Settings") {
            guard self.settingsTab == "extensions" else { return false }
            return try await self.smokeDOM(#"""
            const settings = document.querySelector('#wb-settings-content');
            return !!settings.querySelector('[data-extension="woody.quickjs-tools"]')
              && !!settings.querySelector('[data-action="woody.plugins.install"]')
              && !document.querySelector('#wb-activitybar [data-sidebar="extensions"]');
            """#) as? Bool == true
        }
        let menuOpened = try await smokeDOM(#"""
        const search = document.getElementById('wb-extension-search');
        search.value = 'QuickJS Editing Tools';
        search.dispatchEvent(new Event('input', {bubbles:true}));
        const results = [...document.querySelectorAll('#wb-extension-list [data-extension]')];
        if (results.length !== 1 || results[0].dataset.extension !== 'woody.quickjs-tools') return false;
        results[0].querySelector('[data-extension-menu]').click();
        const output = [...document.querySelectorAll('#wb-menu:not([hidden]) .wb-menu-item')]
          .find(item => item.textContent.trim() === 'Show Extension Output');
        output?.click();
        return !!output;
        """#) as? Bool
        guard menuOpened == true else { throw smokeError("Extension search or actions failed inside Settings") }
        try await smokeWait("Extension output returns to the workbench") {
            !self.settingsVisible && self.panelVisible && self.panelTab == "Extensions"
        }
    }
    private func smokeFileIconResources() async throws {
        try await smokeWait("File tree and editor tabs load packaged SVGs") {
            try await self.smokeDOM(#"""
            const expected = {
              '[data-file$="/main.c"] img': 'file_type_c.svg',
              '[data-file$="/CMakeLists.txt"] img': 'file_type_cmake.svg',
              '.wb-document-tab.is-active img': 'file_type_c.svg',
            };
            return Object.entries(expected).every(([selector, asset]) => {
              const icon = document.querySelector(selector);
              return icon?.complete && icon.naturalWidth > 0 && icon.getAttribute('src') === 'vscode-icons/' + asset;
            });
            """#) as? Bool == true
        }
        execute("woody.files.quickOpen")
        try await smokeWait("Quick Open loads the same C file icon") {
            try await self.smokeDOM(#"""
            const icon = document.querySelector('#wb-palette-backdrop:not([hidden]) #wb-palette-results img[src="vscode-icons/file_type_c.svg"]');
            return !!icon?.complete && icon.naturalWidth > 0;
            """#) as? Bool == true
        }
        await handleWorkbenchAction("closePalette",[:])
    }
    private func smokeNestedWorkbenchFileClicks(_ doc:DocumentBuffer,checks:inout [String:Any]) async throws {
        sidebar="files";sidebarVisible=true;scheduleWorkbenchUpdate()
        var results=[String:Any]()
        for directory in ["/build","/build/debug"] {
            let selector="[data-file$=\"\(directory)\"]"
            try await smokeWait("Nested directory click target \(directory)") {try await self.smokeDOM("return !!document.querySelector(selector)",arguments:["selector":selector]) as? Bool==true}
            let click=try await smokeNativeWorkbenchClick(selector+" .wb-tree-label",focusEditor:false)
            results[directory]=click
            guard click["clickCount"] as? Int==1 else {throw smokeError("Nested directory did not expand on its first click: \(click)")}
            try await smokeWait("Nested directory expanded \(directory)") {try await self.smokeDOM("return document.querySelector(selector)?.getAttribute('aria-expanded')==='true'",arguments:["selector":selector]) as? Bool==true}
        }
        try await smokeWait("Build folder uses its expanded file icon") {
            try await self.smokeDOM(#"""
            const icon = document.querySelector('[data-file$="/build"] img[src="vscode-icons/folder_type_dist_opened.svg"]');
            return !!icon?.complete && icon.naturalWidth > 0;
            """#) as? Bool == true
        }
        for name in ["build.ninja","cmake_install.cmake","CMakeCache.txt","compile_commands.json"] {
            let selector="[data-file$=\"/build/debug/\(name)\"] .wb-tree-label"
            try await smokeWait("Nested file click target \(name)") {try await self.smokeDOM("return !!document.querySelector(selector)",arguments:["selector":selector]) as? Bool==true}
            let click=try await smokeNativeWorkbenchClick(selector,focusEditor:false)
            results[name]=click
            checks["singleClickNestedFiles"]=results
            guard click["targetPreserved"] as? Bool==true,click["clickCount"] as? Int==1 else {throw smokeError("Nested file lost its first click: \(name): \(click)")}
            try await smokeWait("Native and rendered nested file opened \(name)") {
                guard let active=self.activeDocument,active.url?.lastPathComponent==name else {return false}
                let rendered=try await self.editor.snapshotDocument()
                return rendered?["id"] as? String==active.id && rendered?["text"] as? String==active.text
            }
        }
        let restored=try await smokeNativeWorkbenchClick("[data-file$=\"/main.c\"] .wb-tree-label",focusEditor:false)
        guard restored["clickCount"] as? Int==1 else {throw smokeError("Returning to the source lost its first click")}
        try await smokeWait("Source restored after nested file clicks") {self.activeID==doc.id}
        for other in documents where other.id != doc.id {await close(other)}
        checks["singleClickNestedFiles"]=results
    }
    private func smokeSyntaxHighlighting(_ source:DocumentBuffer,checks:inout [String:Any]) async throws {
        for (name,expected) in [("CMakeLists.txt","cmake"),("module.cmake","cmake"),("CMakeCache.txt","cmake-cache"),("notes.txt","plaintext"),("settings.JSON","json"),("settings.jsonc","json")] {
            let url=root.appendingPathComponent(name)
            guard DocumentBuffer.language(for:url)==expected,LanguageIdentifier.forFile(url)==expected else {throw smokeError("Incorrect language detection for \(name)")}
        }
        let jsoncFile = FileManager.default.temporaryDirectory.appendingPathComponent("woody-smoke-\(UUID().uuidString).jsonc")
        defer { try? FileManager.default.removeItem(at: jsoncFile) }
        try """
        {
          // Editor preferences
          "scale": -0.25,
          "optional": null,
        }
        """.write(to: jsoncFile, atomically: true, encoding: .utf8)
        let fixtures: [(path: String, language: String, tokens: [String: String])] = [
            ("CMakeLists.txt", "cmake", ["cmake_minimum_required": "function"]),
            ("build/debug/cmake_install.cmake", "cmake", ["set": "function"]),
            ("build/debug/CMakeCache.txt", "cmake-cache", ["FILEPATH": "type"]),
            (".woody/launch.json", "json", ["\"stopOnEntry\"": "variable", "false": "number", "\"internalConsole\"": "string"]),
            ("build/debug/compile_commands.json", "json", ["\"directory\"": "variable"]),
            ("comments.jsonc", "json", ["// Editor preferences": "comment", "-0.25": "number", "null": "number"])
        ]
        let syntax = theme.raw["syntax"] as? [String: String] ?? [:]
        var cmakeResults = [String: Any](), jsonResults = [String: Any]()
        for (path, language, tokens) in fixtures {
            openFile(path == "comments.jsonc" ? jsoncFile : root.appendingPathComponent(path))
            guard let doc = activeDocument, doc.language == language else { throw smokeError("Unexpected language for \(path)") }
            if language == "cmake-cache" {
                checks["firstScrolledFrameHighlighted"] = try await smokeCacheScrollHighlighting(doc)
            }
            var colors = [String: String]()
            for (token, style) in tokens {
                let offset = (doc.text as NSString).range(of: token).location
                guard offset != NSNotFound, let color = syntax[style] else { throw smokeError("Missing syntax fixture token or color for \(token)") }
                _ = try await editor.call("reveal", payload: ["id": doc.id, "offset": offset])
                try await smokeWait("Rendered \(token) in \(path)") {
                    let rendered = try await self.smokeDOM(#"""
                    if (json && !document.getElementById('wb-status-details').getAttribute('aria-label')?.includes('JSON')) return null;
                    const probe = document.createElement('span'); probe.style.color = color; document.body.append(probe);
                    const expected = getComputedStyle(probe).color; probe.remove();
                    const element = [...document.querySelectorAll('.cm-content span')].find(span => span.textContent === token && getComputedStyle(span).color === expected);
                    return element ? expected : null;
                    """#, arguments: ["token": token, "color": color, "json": language == "json"]) as? String
                    colors[token] = rendered
                    return rendered != nil
                }
            }
            if language == "json" { jsonResults[path] = colors }
            else if let (token, color) = colors.first {
                cmakeResults[path] = ["highlighted": true, "language": language, "token": token, "color": color]
            }
        }
        activate(source)
        for other in documents where other.id != source.id {await close(other)}
        checks["cmakeSyntaxHighlighting"] = cmakeResults
        checks["jsonSyntaxHighlighting"] = jsonResults
        try await smokeMarkdown(source)
        checks["markdownPreview"] = true
    }
    private func smokeMarkdown(_ source: DocumentBuffer, output: URL? = nil) async throws {
        func waitForDOM(_ label: String, _ script: String) async throws {
            try await smokeWait(label) { try await self.smokeDOM(script) as? Bool == true }
        }
        @discardableResult
        func tabActions(_ doc: DocumentBuffer, choose label: String = "") async throws -> [String] {
            try await smokeWait("File tab for \(doc.title)") {
                try await self.smokeDOM("return [...document.querySelectorAll('#wb-document-tabs [role=tab]')].some(t => t.dataset.document === id)", arguments: ["id": doc.id]) as? Bool == true
            }
            return try await smokeDOM("""
                const tab = [...document.querySelectorAll('#wb-document-tabs [role=tab]')].find(t => t.dataset.document === id);
                const r = tab.getBoundingClientRect();
                tab.dispatchEvent(new MouseEvent('contextmenu', {button: 2, bubbles: true, cancelable: true, clientX: r.left + 8, clientY: r.bottom}));
                const menu = document.querySelector('#wb-menu:not([hidden])');
                const items = [...menu.querySelectorAll('[role=menuitem]')];
                const names = items.map(item => item.querySelector('.wb-menu-label').textContent);
                if (label) {
                  const item = items[names.indexOf(label)];
                  if (!item || item.disabled) throw Error('Missing tab action ' + label);
                  item.click();
                } else {
                  menu.dispatchEvent(new KeyboardEvent('keydown', {key: 'Escape', bubbles: true}));
                }
                return names;
                """, arguments: ["id": doc.id, "label": label]) as? [String] ?? []
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woody-md-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let sample = dir.appendingPathComponent("Writing.md")
        let linked = dir.appendingPathComponent("Guide.markdown")
        let imageFile = dir.appendingPathComponent("插图 #1.png")
        let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
            NSColor.systemTeal.setFill(); rect.fill(); return true
        }
        try NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: imageFile)
        try "# Guide\n\n## 下一节\n".write(to: linked, atomically: true, encoding: .utf8)
        try """
        # 编写编辑器插件

        一个 QuickJS 命令可以把选区里的每一行变成待办事项。先定义**命令名称**，再用 `activate` 把它注册到 Woody。

        > 插件与编辑器共享撤销历史。一次命令里的修改，可以按一次 ⌘Z 撤销。

        ## 注册命令

        ```typescript
        export function activate(editor: Editor) {
          editor.registerCommand("notes.checklist", toChecklist);
        }
        ```

        | 参数 | 用途 |
        | :--- | :--- |
        | `id` | 在命令面板中标识插件 |
        | `handler` | 处理当前选区 |

        ## 验证

        - [x] 注册命令
        - [ ] 测试撤销

        <details><summary>快捷键</summary><kbd>⌘Z</kbd></details>

        [验证](#验证) · [下一节](Guide.markdown#下一节)

        <p align="center"><img src="插图%20%231.png" alt="示意图" width="24"></p>
        """.write(to: sample, atomically: true, encoding: .utf8)
        openFile(sample)
        guard let doc = activeDocument, doc.language == "markdown" else { throw smokeError("Markdown file detection") }
        activate(source)
        try await editor.flush()
        guard try await smokeDOM("return !document.querySelector('#wb-tabs-row [data-action=\"woody.editor.split\"], #wb-markdown-toggle')") as? Bool == true else {
            throw smokeError("Document view actions still occupy the tab bar")
        }
        try await tabActions(doc, choose: "Show Markdown Preview")
        try await waitForDOM("Rendered Markdown and source tokens", """
            const a = document.getElementById('wb-markdown-article');
            const title = [...document.querySelectorAll('.cm-line span')].find(e => e.textContent.includes('编写编辑器插件'));
            return a.querySelector('h1')?.textContent === '编写编辑器插件' && Number(getComputedStyle(title || a).fontWeight) >= 600
              && !!a.querySelector('pre[data-language="typescript"] .tok-keyword')
              && !!a.querySelector('blockquote') && a.querySelectorAll('tbody tr').length === 2
              && !!a.querySelector('li input:checked:disabled') && !!a.querySelector('details kbd')
              && a.querySelector('p[align=center] img')?.naturalWidth === 4;
            """)
        try await waitForDOM("Visible Markdown panes", """
            const region = document.getElementById('wb-editor-region').getBoundingClientRect();
            const preview = document.getElementById('wb-markdown-preview').getBoundingClientRect();
            const editor = document.getElementById('editors').getBoundingClientRect();
            return preview.width >= 200 && preview.height > 80 && editor.width >= 200 && editor.height > 80
              && (region.width < 700 ? preview.top >= editor.bottom - 1 : preview.left >= editor.right - 1);
            """)
        if let output { try await editor.saveSnapshot(to: output.appendingPathComponent("markdown.png")) }
        let shortcut = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: editor.webView.window?.windowNumber ?? 0,
            context: nil, characters: "V", charactersIgnoringModifiers: "V", isARepeat: false, keyCode: 9)
        let router = KeyboardRouter(model: self)
        guard let shortcut, router.handle(shortcut) == nil else { throw smokeError("Markdown preview shortcut") }
        try await waitForDOM("Shortcut closes preview", "return document.getElementById('wb-markdown-preview').hidden")
        _ = router.handle(shortcut)
        try await waitForDOM("Shortcut reopens preview", "return !!document.querySelector('#wb-markdown-article details')")
        _ = try await smokeDOM("document.querySelector('#wb-markdown-article details').open = true")
        _ = try await editor.call("reveal", payload: ["id": doc.id, "offset": (doc.text as NSString).length])
        _ = try await editor.call("command", payload: ["id": "woody.editor.insert", "args": ["text": "\n\n### 未保存的标题"]])
        try await waitForDOM("Unsaved edit in preview", "return !!document.getElementById('woody-md-未保存的标题') && document.querySelector('#wb-markdown-article details').open")
        _ = try await editor.call("command", payload: ["id": "woody.editor.undo"])
        try await editor.flush()
        try await waitForDOM("Undo in preview", "return !document.getElementById('woody-md-未保存的标题')")
        _ = try await smokeDOM("document.querySelector('#wb-markdown-article a').click()")
        try await waitForDOM("In-document heading link", "return document.getElementById('wb-markdown-preview').scrollTop > 0")
        _ = try await smokeDOM("document.querySelectorAll('#wb-markdown-article a')[1].click()")
        try await waitForDOM("Relative Markdown link", "return document.querySelector('#wb-markdown-article h1')?.textContent === 'Guide'")
        let linkedDocument = activeDocument
        // An inactive Markdown tab can request its own preview even while another preview is open.
        try await tabActions(doc, choose: "Show Markdown Preview")
        try await waitForDOM("Inactive tab opens its own preview", "return !!document.getElementById('woody-md-注册命令')")
        try await smokeEditorMenu("Hide Markdown Preview")
        try await waitForDOM("Editor menu hides preview", "return document.getElementById('wb-markdown-preview').hidden")
        try await smokeEditorMenu("Show Markdown Preview")
        try await waitForDOM("Editor menu opens preview", "return !!document.getElementById('woody-md-注册命令')")
        try await tabActions(doc, choose: "Split Editor")
        try await smokeWait("Split from tab menu") { self.splitCount == 2 && self.activePane == 1 }
        if let linkedDocument { activate(linkedDocument) }
        try await waitForDOM("Linked document in second pane", "return document.querySelectorAll('#editors .pane')[1]?.textContent.includes('Guide') === true")
        try await smokeEditorMenu("Close Split", pane: 1)
        try await smokeWait("Close split keeps its document") {
            guard self.splitCount == 1, self.activeID == linkedDocument?.id else { return false }
            return try await self.smokeDOM("return document.querySelectorAll('#editors .pane').length === 1 && document.querySelector('#pane-0 .cm-content')?.textContent.includes('Guide')") as? Bool == true
        }
        _ = try await smokeDOM("const center = document.getElementById('wb-center'); center.style.flex = '0 0 560px'")
        try await waitForDOM("Narrow stacked layout", """
            const panel = document.getElementById('wb-markdown-preview').getBoundingClientRect();
            const editor = document.getElementById('editors').getBoundingClientRect();
            return panel.width > 500 && editor.height > 0 && panel.top >= editor.bottom - 1;
            """)
        _ = try await smokeDOM("document.getElementById('wb-center').style.removeProperty('flex')")
        activate(source)
        if source.language == "markdown" {
            if let linkedDocument, linkedDocument.id != source.id { await close(linkedDocument) }
            await close(doc)
            try await editor.flush()
            if let output {
                _ = try await smokeDOM("""
                    const images = [...document.querySelectorAll('#wb-markdown-article img')].filter(img => img.src.startsWith('woody-markdown:'));
                    await Promise.all(images.map(img => img.decode()));
                    if (images.some(img => !img.naturalWidth)) throw Error('Local Markdown image failed to decode');
                    return true;
                    """)
                // A WebKit snapshot can precede presentation of a newly decoded image layer.
                try await Task.sleep(nanoseconds: 150_000_000)
                try await editor.saveSnapshot(to: output.appendingPathComponent("markdown-document.png"))
            }
            try await tabActions(source, choose: "Hide Markdown Preview")
        } else {
            try await waitForDOM("Markdown preview hidden for source code", "return document.getElementById('wb-markdown-preview').hidden")
            let actions = try await tabActions(source)
            guard actions.contains("Split Editor"), !actions.contains(where: { $0.contains("Markdown Preview") }) else { throw smokeError("Incorrect source tab actions") }
            activate(doc)
            try await waitForDOM("Markdown preview restored", "return !!document.getElementById('woody-md-验证')")
            try await tabActions(doc, choose: "Hide Markdown Preview")
            activate(source)
            if let linkedDocument, linkedDocument.id != source.id { await close(linkedDocument) }
            await close(doc)
        }
    }

    private func smokeCacheScrollHighlighting(_ doc: DocumentBuffer) async throws -> [String: Any] {
        guard let tail = doc.text.split(separator: "\n").last(where: { $0.hasPrefix("CMAKE_") && $0.contains(":INTERNAL=") }) else {
            throw smokeError("CMake cache is missing a final internal entry")
        }
        try await smokeWait("CMake cache renders its first lines before scrolling") {
            try await self.smokeDOM("""
            return !!document.querySelector('.cm-content[data-language="cmake-cache"] .cm-line span');
            """) as? Bool == true
        }
        let result = try await smokeDOM(#"""
        const scroller = document.querySelector('.cm-scroller');
        const nextFrame = () => new Promise(resolve => { requestAnimationFrame(resolve); setTimeout(resolve, 25); });
        // Allow the initial layout and focus to settle before scrolling.
        await nextFrame();
        await window.woody.receive({kind:'stats'});
        const key = tail.slice(0, tail.indexOf(':'));
        scroller.scrollTop = scroller.scrollHeight;
        const started = performance.now();
        let rows = [];
        while (performance.now() - started < 1000) {
          await nextFrame();
          await window.woody.receive({kind:'stats'});
          rows = [...scroller.querySelectorAll('.cm-line')];
          const row = rows.find(line => line.textContent.startsWith(key + ':INTERNAL='));
          if (row) {
            return {
              styled: [...row.querySelectorAll('span')].some(span => span.textContent === 'INTERNAL'),
              elapsedMs: Math.round(performance.now() - started)
            };
          }
        }
        return {scrollTop:scroller.scrollTop, scrollHeight:scroller.scrollHeight, lastLines:rows.slice(-3).map(row=>row.textContent)};
        """#, arguments: ["tail": String(tail)]) as? [String: Any] ?? [:]
        guard result["styled"] as? Bool == true else {
            throw smokeError("CMake cache lacked syntax highlighting when the final lines first appeared: \(result)")
        }
        return result
    }
    private func smokeClickBreakpoint(_ doc:DocumentBuffer,line:Int,number:Bool=false) async throws {
        _=try await editor.call("reveal",payload:["id":doc.id,"position":["line":line-1,"character":0]])
        try await smokeWait("Visible breakpoint target at line \(line)") {
            let result=try await self.smokeDOM(#"""
            const pane=document.querySelector('#editors .pane');
            const target=number ? [...pane.querySelectorAll('.cm-lineNumbers .cm-gutterElement')].find(e=>e.textContent.trim()===String(line)&&getComputedStyle(e).visibility!=='hidden') : pane.querySelector('[data-breakpoint-line="'+line+'"]');
            if(!target)return false;
            const r=target.getBoundingClientRect();return r.width>0&&r.height>0;
            """#,arguments:["line":line,"number":number])
            return result as? Bool==true
        }
        let result=try await smokeDOM(#"""
        const pane=document.querySelector('#editors .pane');
        const target=number ? [...pane.querySelectorAll('.cm-lineNumbers .cm-gutterElement')].find(e=>e.textContent.trim()===String(line)&&getComputedStyle(e).visibility!=='hidden') : pane.querySelector('[data-breakpoint-line="'+line+'"]');
        if(!target)throw Error('Breakpoint click target disappeared');
        const r=target.getBoundingClientRect(),point={clientX:r.left+r.width/2,clientY:r.top+r.height/2,button:0,buttons:1,bubbles:true,cancelable:true};
        target.dispatchEvent(new MouseEvent('mousedown',point));
        target.dispatchEvent(new MouseEvent('mouseup',{...point,buttons:0}));
        return true;
        """#,arguments:["line":line,"number":number])
        guard result as? Bool==true else {throw smokeError("The breakpoint DOM click did not dispatch")}
    }
    private func smokePanelClick(_ tab:String) async throws {
        let clicked=try await smokeDOM(#"""
        const button=[...document.querySelectorAll('[data-panel-tab]')].find(e=>e.dataset.panelTab===tab);
        if(!button)throw Error('Missing panel tab '+tab);
        button.click();return true;
        """#,arguments:["tab":tab])
        guard clicked as? Bool==true else {throw smokeError("Could not click the \(tab) panel")}
        try await smokeWait("Native and Web \(tab) panel selection") {
            let state=try await self.editor.call("workbenchStats") as? [String:Any] ?? [:]
            return self.panelVisible && self.panelTab==tab && state["panelTab"] as? String==tab && state["panelVisible"] as? Bool==true
        }
    }
    private func smokeShellSnapshot() async throws -> [String:Any] {
        let statistics=try await editor.call("stats") as? [String:Any] ?? [:]
        let state=statistics["terminal"] as? [String:Any] ?? [:]
        return (state["sessions"] as? [[String:Any]] ?? []).first(where:{$0["id"] as? String=="shell"}) ?? [:]
    }
    private func smokeEditorMenu(_ label:String, pane:Int = 0) async throws {
        let opened=try await smokeDOM(#"""
        const line=document.querySelectorAll('#editors .pane')[pane]?.querySelector('.cm-content .cm-line');
        if(!line)throw Error('No editor line for context menu');
        const r=line.getBoundingClientRect();
        line.dispatchEvent(new MouseEvent('contextmenu',{button:2,buttons:0,bubbles:true,cancelable:true,clientX:r.left+12,clientY:r.top+r.height/2}));
        return !!document.querySelector('.woody-editor-menu');
        """#,arguments:["pane":pane])
        guard opened as? Bool==true else {throw smokeError("Editor right-click did not open the custom menu")}
        let clicked=try await smokeDOM(#"""
        const menu=document.querySelector('.woody-editor-menu');
        if(!menu)throw Error('Editor menu closed before selecting '+label);
        const button=[...menu.querySelectorAll('button')].find(e=>e.querySelector('.ei-menu-label')?.textContent===label);
        if(!button||button.disabled)throw Error('Unavailable context action '+label);
        button.click();return true;
        """#,arguments:["label":label])
        guard clicked as? Bool==true else {throw smokeError("Editor context action \(label) did not dispatch")}
    }
    private func smokeWebWorkbench(_ doc:DocumentBuffer,original:String,reportPath:String,checks:inout [String:Any]) async throws {
        guard let path=doc.url?.path,!isESPWorkspace else {throw smokeError("Workbench smoke requires the normal native fixture")}
        guard (breakpoints[path] ?? []).isEmpty else {throw smokeError("Workbench smoke requires an empty initial breakpoint set")}
        sidebar="files";sidebarVisible=true;setWorkbenchPanel("Build");scheduleWorkbenchUpdate()
        try await smokeWait("Compact Web workbench layout") {
            let state=try await self.editor.call("workbenchStats") as? [String:Any] ?? [:]
            let height=(state["toolbarHeight"] as? NSNumber)?.doubleValue ?? 0
            return state["sidebarVisible"] as? Bool==true && height>0 && state["panelTab"] as? String=="Build" && state["panelVisible"] as? Bool==true
        }
        let layout=try await editor.call("workbenchStats") as? [String:Any] ?? [:]
        let toolbar=(layout["toolbarHeight"] as? NSNumber)?.doubleValue ?? 0,side=(layout["sidebarWidth"] as? NSNumber)?.doubleValue ?? 0,tabs=(layout["tabsHeight"] as? NSNumber)?.doubleValue ?? 0
        guard layout["nativeSelectCount"] as? Int==0,toolbar>0,toolbar<=40,side>=164,side<=230,tabs>0,tabs<=34 else {throw smokeError("Workbench is not compact or retains native select controls: \(layout)")}
        guard layout["serialVisible"] as? Bool==false,!(layout["visiblePanelTabs"] as? [String] ?? []).contains("Serial") else {throw smokeError("A normal workspace exposes the Serial Monitor tab")}
        checks["compactWebWorkbench"]=layout
        let screenshots=URL(fileURLWithPath:reportPath).deletingLastPathComponent()
        let workbenchImage=screenshots.appendingPathComponent("workbench.png")
        try await editor.saveSnapshot(to:workbenchImage);checks["workbenchSnapshot"]=workbenchImage.path

        try await smokeClickBreakpoint(doc,line:4)
        try await smokeWait("Gutter click reaches Native breakpoint model") {self.breakpoints[path]==[4]}
        try await smokeClickBreakpoint(doc,line:4,number:true)
        try await smokeWait("Line number click removes Native breakpoint") {(self.breakpoints[path] ?? []).isEmpty}
        try await smokeClickBreakpoint(doc,line:4)
        try await smokeWait("Breakpoint re-added before line edit") {self.breakpoints[path]==[4]}
        _=try await editor.call("reveal",payload:["id":doc.id,"offset":0])
        _=try await editor.call("command",payload:["id":"woody.editor.insert","args":["text":"// Woody breakpoint mapping\n"]]);try await editor.flush()
        try await smokeWait("Edited breakpoint line maps to Native line 5") {self.breakpoints[path]==[5]}
        _=try await editor.call("command",payload:["id":"woody.editor.undo"]);try await editor.flush()
        try await smokeWait("Undo restores Native breakpoint line 4") {self.breakpoints[path]==[4] && doc.text==original && !doc.isDirty}
        let breakpointStats=try await editor.call("stats") as? [String:Any] ?? [:]
        let records=(breakpointStats["paneStates"] as? [[String:Any]] ?? []).first?["breakpoints"] as? [[String:Any]] ?? []
        guard records.count==1,records.first?["line"] as? Int==4 else {throw smokeError("Native and rendered breakpoint positions disagree after undo")}
        try await smokeClickBreakpoint(doc,line:4,number:true)
        try await smokeWait("Breakpoint test cleanup") {(self.breakpoints[path] ?? []).isEmpty}
        checks["gutterAndLineNumberNativeBreakpoints"]=true;checks["breakpointInsertUndoMapping"]=true

        try await smokeNativeContextClipboard(doc,original:original,checks:&checks)
        await languageTail?.value
        _=try await editor.call("reveal",payload:["id":doc.id,"position":["line":8,"character":17]])
        do {
        let moved=try await smokeDOM(#"""
        const line=[...document.querySelectorAll('#editors .pane .cm-content .cm-line')].find(e=>/\banswer\s*=\s*add\s*\(/.test(e.textContent));
        if(!line)throw Error('No add invocation in the rendered fixture');
        const offset=line.textContent.search(/\badd\s*\(/)+1,walker=document.createTreeWalker(line,NodeFilter.SHOW_TEXT);
        let node,count=0,range=null;
        while(node=walker.nextNode()){if(count+node.textContent.length>offset){range=document.createRange();range.setStart(node,offset-count);range.setEnd(node,Math.min(node.textContent.length,offset-count+1));break;}count+=node.textContent.length;}
        if(!range)throw Error('Could not locate hover symbol text');
        const r=range.getBoundingClientRect(),x=r.left+r.width/2,y=r.top+r.height/2;
        const target=document.elementFromPoint(x,y)||range.startContainer.parentElement;
        target.dispatchEvent(new MouseEvent('mousemove',{bubbles:true,clientX:x,clientY:y,buttons:0}));
        return {symbol:'add',x,y};
        """#)
        checks["hoverPointer"]=moved
        var hoverVisualVerification=[String:Any]()
        let allowOccludedHover=ProcessInfo.processInfo.arguments.contains("--smoke-allow-occluded")
        try await smokeWait("LSP mouse hover renders rich documentation",timeout:12) {
            let result=try await self.smokeDOM(#"""
            const semantic=()=>{
                const el=document.querySelector('.cm-tooltip-hover .woody-hover');
                return !!el&&el.dataset.renderer==='markdown-dom'&&el.textContent.includes('add')&&el.textContent.includes('int')&&el.querySelectorAll('code').length>0&&!/###|```/.test(el.textContent);
            };
            if(!semantic())return {ready:false};
            const state=()=>({documentVisibility:document.visibilityState,documentHasFocus:document.hasFocus(),allowOccludedFlag:allowOccluded});
            if(allowOccluded&&document.visibilityState==='hidden')return {ready:true,measured:false,reason:'locked-or-occluded WKWebView; no rAF',...state()};
            const visible=()=>{
                const el=document.querySelector('.cm-tooltip-hover .woody-hover'),popup=el?.closest('.cm-tooltip-hover');
                if(!el||!popup||el.dataset.renderer!=='markdown-dom'||!el.textContent.includes('add'))return false;
                const r=el.getBoundingClientRect(),style=getComputedStyle(el),popupStyle=getComputedStyle(popup);
                if(r.width<=0||r.height<=0||r.left<0||r.top<0||r.right>innerWidth||r.bottom>innerHeight||style.visibility!=='visible'||popupStyle.visibility!=='visible'||Number(style.opacity)===0||Number(popupStyle.opacity)===0)return false;
                return document.elementFromPoint(r.left+r.width/2,r.top+r.height/2)?.closest('.cm-tooltip-hover')===popup;
            };
            if(!visible())return {ready:false};
            await new Promise(resolve=>requestAnimationFrame(resolve));
            return {ready:semantic()&&visible(),measured:true,...state()};
            """#,arguments:["allowOccluded":allowOccludedHover]) as? [String:Any] ?? [:]
            guard result["ready"] as? Bool==true else {return false}
            hoverVisualVerification=result;hoverVisualVerification.removeValue(forKey:"ready")
            return true
        }
        let hover=try await smokeDOM(#"""
        const el=document.querySelector('.cm-tooltip-hover .woody-hover'),r=el.getBoundingClientRect();
        return {text:el.textContent,headings:el.querySelectorAll('h4,h5,h6').length,codeBlocks:el.querySelectorAll('pre code').length,inlineCode:el.querySelectorAll('code').length,rawMarkdown:/###|```/.test(el.textContent),left:r.left,top:r.top,right:r.right,bottom:r.bottom,width:r.width,height:r.height,visibility:getComputedStyle(el).visibility,onTop:document.elementFromPoint(r.left+r.width/2,r.top+r.height/2)?.closest('.cm-tooltip-hover')===el.closest('.cm-tooltip-hover')};
        """#) as? [String:Any] ?? [:]
        guard hover["rawMarkdown"] as? Bool==false,(hover["inlineCode"] as? Int ?? 0)>0,(hover["text"] as? String ?? "").contains("int") else {throw smokeError("LSP hover still contains raw Markdown or lacks styled code: \(hover)")}
        checks["lspMouseHoverDOM"]=hover
        checks["hoverVisualVerification"]=hoverVisualVerification
        if hoverVisualVerification["measured"] as? Bool==true {
            let hoverImage=screenshots.appendingPathComponent("hover.png")
            try await editor.saveSnapshot(to:hoverImage);checks["hoverSnapshot"]=hoverImage.path
        }
        _=try await smokeDOM("const content=document.querySelector('.cm-content');content.dispatchEvent(new MouseEvent('mouseleave',{bubbles:true,relatedTarget:document.body}));return true")
        } catch {
            if let diagnostic=try? await smokeDOM(#"""
            const describe=el=>{
                if(!el)return null;
                const r=el.getBoundingClientRect(),s=getComputedStyle(el),hit=document.elementFromPoint(r.left+r.width/2,r.top+r.height/2);
                return {tag:el.tagName,id:el.id,className:el.className,rect:{left:r.left,top:r.top,right:r.right,bottom:r.bottom,width:r.width,height:r.height},style:{display:s.display,visibility:s.visibility,position:s.position,zIndex:s.zIndex,overflow:s.overflow,overflowX:s.overflowX,overflowY:s.overflowY,transform:s.transform,contain:s.contain,opacity:s.opacity,maxWidth:s.maxWidth,maxHeight:s.maxHeight},elementFromPoint:hit?{tag:hit.tagName,id:hit.id,className:hit.className,outerHTML:hit.outerHTML.slice(0,2000)}:null,outerHTML:el.outerHTML.slice(0,6000)};
            };
            const tooltip=document.querySelector('.cm-tooltip-hover'),hover=document.querySelector('.woody-hover'),parents=[];
            let parent=(tooltip||hover)?.parentElement;
            for(let i=0;parent&&i<6;i++,parent=parent.parentElement)parents.push(describe(parent));
            return {documentVisibility:document.visibilityState,documentHasFocus:document.hasFocus(),viewport:{width:innerWidth,height:innerHeight,scrollX,scrollY},tooltip:describe(tooltip),hover:describe(hover),parents,editor:describe(document.querySelector('.cm-editor')),scroller:describe(document.querySelector('.cm-scroller')),content:describe(document.querySelector('.cm-content'))};
            """#) {checks["hoverFailureDOM"]=diagnostic}
            let failedImage=screenshots.appendingPathComponent("hover-failed.png")
            do {try await editor.saveSnapshot(to:failedImage);checks["hoverFailureSnapshot"]=failedImage.path}
            catch {checks["hoverFailureSnapshotError"]=error.localizedDescription}
            throw error
        }

        try await smokePanelClick("Terminal")
        try await smokeWait("Interactive shell and xterm ready",timeout:15) {
            let shell=try await self.smokeShellSnapshot()
            return shell["state"] as? String=="running" && shell["mounted"] as? Bool==true && (shell["columns"] as? Int ?? 0)>0 && (shell["rows"] as? Int ?? 0)>0
        }
        _=try await editor.call("terminalInput",payload:["session":"shell","data":"printf '__WOODY_WEB_%s__\\n' 42\r"])
        try await smokeWait("xterm input traverses Native PTY and returns printf output") {
            (try await self.smokeShellSnapshot()["text"] as? String ?? "").contains("__WOODY_WEB_42__")
        }
        _=try await editor.call("terminalInput",payload:["session":"shell","data":"printf '__WOODY_WEB_%s__\\n' SLEEP_STARTED; sleep 30\r"])
        try await smokeWait("Foreground sleep command starts") {
            (try await self.smokeShellSnapshot()["text"] as? String ?? "").contains("__WOODY_WEB_SLEEP_STARTED__")
        }
        _=try await editor.call("terminalInput",payload:["session":"shell","data":"\u{3}"])
        _=try await editor.call("terminalInput",payload:["session":"shell","data":"printf '__WOODY_WEB_%s__\\n' AFTER_CTRL_C\r"])
        try await smokeWait("Ctrl-C interrupts the foreground process and shell accepts input") {
            (try await self.smokeShellSnapshot()["text"] as? String ?? "").contains("__WOODY_WEB_AFTER_CTRL_C__")
        }
        checks["interactiveTerminalPTY"]=true;checks["terminalCtrlCRecovery"]=true
        let token=UUID().uuidString
        let build="__WOODY_BUILD_\(token)__",debug="__WOODY_DEBUG_\(token)__",serial="__WOODY_SERIAL_\(token)__"
        appendOutput("Build",build+"\n");appendOutput("Debug Console",debug+"\n");appendOutput("Serial",serial+"\n")
        for (tab,expected,excluded) in [("Build",build,debug),("Debug Console",debug,build)] {
            try await smokePanelClick(tab)
            try await smokeWait("Isolated \(tab) output channel") {
                let text=try await self.smokeDOM("return document.querySelector('#wb-output-text').textContent") as? String ?? ""
                return text.contains(expected) && !text.contains(excluded) && !text.contains(serial)
            }
        }
        try await smokePanelClick("Terminal")
        let shell=try await smokeShellSnapshot(),shellText=shell["text"] as? String ?? ""
        guard !shellText.contains(build),!shellText.contains(debug),!shellText.contains(serial) else {throw smokeError("Output channels were merged into the shell terminal")}
        let afterOutput=try await editor.call("workbenchStats") as? [String:Any] ?? [:]
        guard !(afterOutput["visiblePanelTabs"] as? [String] ?? []).contains("Serial") else {throw smokeError("Writing Serial output exposed Serial in a normal workspace")}
        checks["outputChannelIsolation"]=true;checks["normalWorkspaceHidesSerial"]=true;checks["terminalShell"]=shell
        let terminalImage=screenshots.appendingPathComponent("terminal.png")
        try await editor.saveSnapshot(to:terminalImage);checks["terminalSnapshot"]=terminalImage.path
        try await smokePanelClick("Build")
        _=try await editor.call("focus");try await editor.flush()
        try await smokeWait("Editor focus restored after terminal and context menu") {self.editor.hasFocus}
        guard doc.text==original,!doc.isDirty,(breakpoints[path] ?? []).isEmpty else {throw smokeError("Web workbench checks did not restore the source and breakpoints")}
        checks["webWorkbenchCleanup"]=true
    }
    private func smokeNativeContextClipboard(_ doc:DocumentBuffer,original:String,checks:inout [String:Any]) async throws {
        let board=NSPasteboard.general,initialCount=board.changeCount
        var saved=[[(NSPasteboard.PasteboardType,Data)]]()
        for item in board.pasteboardItems ?? [] {
            var types=[(NSPasteboard.PasteboardType,Data)]()
            for type in item.types {
                guard let data=item.data(forType:type) else {throw smokeError("Could not preserve clipboard type \(type.rawValue) before the context-menu test")}
                types.append((type,data))
            }
            saved.append(types)
        }
        guard board.changeCount==initialCount else {throw smokeError("Clipboard changed while its full contents were being saved")}
        var ownedChangeCount:Int?
        func restoreClipboard()->String {
            guard let owned=ownedChangeCount else {return "unchanged"}
            guard board.changeCount==owned else {ownedChangeCount=nil;return "preserved-new-owner"}
            let items=saved.map {types -> NSPasteboardItem in
                let item=NSPasteboardItem();for (type,data) in types {item.setData(data,forType:type)};return item
            }
            board.clearContents();ownedChangeCount=board.changeCount
            guard items.isEmpty || board.writeObjects(items) else {return "restore-failed"}
            ownedChangeCount=nil;return "restored-all-items-and-types"
        }
        defer {_=restoreClipboard()}
        let token=UUID().uuidString,copy="// Woody context copy \(token) · 中文🙂\n",paste="// Woody context paste \(token) · 中文🙂\n"
        _=try await editor.call("reveal",payload:["id":doc.id,"offset":0])
        _=try await editor.call("command",payload:["id":"woody.editor.insert","args":["text":copy]]);try await editor.flush()
        _=try await editor.call("open",payload:["id":doc.id,"selection":["anchor":0,"head":(copy as NSString).length]])
        try await smokeEditorMenu("Copy")
        try await smokeWait("Right-click Copy reaches Native NSPasteboard") {board.string(forType:.string)==copy}
        ownedChangeCount=board.changeCount
        let selection=try await editor.snapshotDocument(doc.id)?["selection"] as? [String:Any] ?? [:]
        guard selection["anchor"] as? Int==0,selection["head"] as? Int==(copy as NSString).length else {throw smokeError("Right-click destroyed the original editor selection")}
        guard board.changeCount==ownedChangeCount else {throw smokeError("Clipboard ownership changed before the paste test")}
        board.clearContents();ownedChangeCount=board.changeCount
        guard board.setString(paste,forType:.string) else {throw smokeError("Could not prepare the owned pasteboard item")}
        ownedChangeCount=board.changeCount
        try await smokeEditorMenu("Paste")
        try await smokeWait("Right-click Paste reads the Native pasteboard") {doc.text==paste+original}
        try await editor.flush()
        _=try await editor.call("command",payload:["id":"woody.editor.undo"]);try await editor.flush()
        guard doc.text==copy+original else {throw smokeError("Context-menu paste was not one undoable edit")}
        _=try await editor.call("command",payload:["id":"woody.editor.undo"]);try await editor.flush()
        guard doc.text==original,!doc.isDirty else {throw smokeError("Context-menu clipboard test did not undo to the saved source")}
        let restored=restoreClipboard()
        guard restored != "restore-failed" else {throw smokeError("Could not restore the saved clipboard items")}
        checks["nativeContextClipboard"]=["copy":true,"paste":true,"preservedSelection":true,"pasteUndoSingleEdit":true,"savedItems":saved.count,"savedTypes":saved.reduce(0){$0+$1.count},"restoration":restored,"restorePolicy":"Only while NSPasteboard changeCount is still owned by this test"]
    }
    private func smokeWorkspaceTerminalReset(_ retiredTaskOutput:((String,String,Bool)->Void)?,reportPath:String,checks:inout [String:Any]) async throws {
        guard let retiredTaskOutput else {throw smokeError("No previous task output callback to verify workspace isolation")}
        let next=URL(fileURLWithPath:reportPath).deletingLastPathComponent().appendingPathComponent("switched-workspace-\(UUID().uuidString)",isDirectory:true)
        try FileManager.default.createDirectory(at:next,withIntermediateDirectories:true)
        let previousGeneration=workspaceGeneration
        await openWorkspace(next)
        guard workspaceGeneration != previousGeneration,root==next.resolvingSymlinksInPath(),documents.isEmpty else {throw smokeError("Smoke could not switch to its empty workspace")}
        try await smokeWait("Workspace switch clears previous terminal sessions and shell history") {
            let native=self.terminal.snapshot["sessions"] as? [[String:Any]] ?? []
            let shell=try await self.smokeShellSnapshot()
            let stats=try await self.editor.call("stats") as? [String:Any] ?? [:]
            let web=(stats["terminal"] as? [String:Any])?["sessions"] as? [[String:Any]] ?? []
            return native.count==1 && native.first?["id"] as? String=="shell" && native.first?["state"] as? String=="idle" && web.count==1 && shell["state"] as? String=="idle" && !(shell["text"] as? String ?? "").contains("__WOODY_WEB_42__")
        }
        let token=UUID().uuidString,stale="__WOODY_STALE_\(token)__",current="__WOODY_CURRENT_\(token)__"
        retiredTaskOutput("smoke.retired.pty",stale+"\n",true)
        taskService.onTaskOutput?("smoke.current.output",current+"\n",false)
        try await smokeWait("Current workspace output callback completes after stale callback probe") {
            (self.output.snapshots["Build"] ?? "").contains(current)
        }
        let native=terminal.snapshot["sessions"] as? [[String:Any]] ?? []
        let shell=try await smokeShellSnapshot()
        guard native.count==1,native.first?["id"] as? String=="shell",native.first?["state"] as? String=="idle",!(shell["text"] as? String ?? "").contains(stale),!output.snapshots.values.contains(where:{$0.contains(stale)}) else {throw smokeError("A retired task callback recreated a terminal session in the new workspace")}
        setWorkbenchPanel("Build");scheduleWorkbenchUpdate()
        try await smokeWait("New workspace panel is visible") {
            let state=try await self.editor.call("workbenchStats") as? [String:Any] ?? [:]
            return state["panelVisible"] as? Bool==true && state["panelTab"] as? String=="Build"
        }
        try await smokePanelClick("Terminal")
        try await smokeWait("New shell starts in the new workspace",timeout:15) {
            let native=self.terminal.snapshot["sessions"] as? [[String:Any]] ?? []
            let shell=native.first(where:{$0["id"] as? String=="shell"})
            return shell?["state"] as? String=="running" && shell?["cwd"] as? String==self.root.path
        }
        checks["workspaceTerminalReset"]=["staleCallbackRejected":true,"previousSessionsRemoved":true,"oldShellHistoryCleared":true,"shellDirectory":root.path]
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

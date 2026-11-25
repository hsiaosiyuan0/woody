import AppKit
import WoodyCore

extension WorkspaceModel {
    func discoverPlugins() {
        var directories:[URL]=[]
        if let bundled=Bundle.main.resourceURL?.appendingPathComponent("Extensions") { directories.append(bundled) }
        #if DEBUG
        let development=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Extensions")
        if FileManager.default.fileExists(atPath:development.path) { directories.append(development) }
        if plugins.helperExecutable.map({!FileManager.default.isExecutableFile(atPath:$0.path)}) ?? true {
            let local=development.deletingLastPathComponent().appendingPathComponent(".build/tools/woody-quickjs-host")
            if FileManager.default.isExecutableFile(atPath:local.path) { plugins.helperExecutable=local }
        }
        #endif
        if let workspace { directories.append(workspace.appendingPathComponent(".woody/extensions")) }
        plugins.discover(directories:directories)
        refreshPluginContributions()
    }
    func refreshPluginContributions() {
        var defaults:[String:Any]=[:]
        for plugin in plugins.plugins where plugin.enabled {
            let contributions=plugin.manifest["contributes"] as? [String:Any] ?? [:]
            let configuration=contributions["configuration"] as? [String:Any] ?? [:]
            for (key,property) in configuration["properties"] as? [String:[String:Any]] ?? [:] {if let value=property["default"]{defaults[key]=value}}
        }
        settings.applyPluginDefaults(defaults)
        settings.pluginBindings=plugins.contributions("keybindings")
        let previousThemeIDs=pluginThemeIDs
        var currentThemeIDs=Set<String>()
        settings.themes.removeAll { previousThemeIDs.contains($0.id) && $0.id != "woody.theme.one-dark-pro" }
        for item in plugins.contributions("themes") {
            guard let path=item["path"] as? String,let package=item["packagePath"] as? String else { continue }
            let url=URL(fileURLWithPath:package).appendingPathComponent(path)
            guard let raw=try? settings.readObject(url),let id=raw["id"] as? String,(try? settings.validateTheme(raw)) != nil else { continue }
            currentThemeIDs.insert(id)
            if !settings.themes.contains(where:{$0.id==id}) { settings.themes.append(WoodyTheme(id:id,name:raw["name"] as? String ?? id,raw:raw)) }
        }
        pluginThemeIDs=currentThemeIDs
        let selectedID=settings.values["appearance.theme"] as? String ?? "woody.theme.one-dark-pro"
        if let selected=settings.themes.first(where:{$0.id==selectedID}) ?? settings.themes.first(where:{$0.id=="woody.theme.one-dark-pro"}) ?? settings.themes.first {
            let changed=settings.theme.id != selected.id || !NSDictionary(dictionary:settings.theme.raw).isEqual(to:selected.raw)
            settings.values["appearance.theme"]=selected.id
            if changed { settings.theme=selected }
        }
        var currentTaskIDs=Set<String>()
        for (category,kind) in [("buildProviders","buildProvider"),("taskProviders","taskProvider")] {
            for item in plugins.contributions(category) {
                guard let id=item["id"] as? String else { continue }
                currentTaskIDs.insert(id)
                taskService.registerProvider(id:id) { [weak self] context in
                    guard let self else { throw CancellationError() }
                    return try await self.resolvePluginTask(id:id,kind:kind,context:context)
                }
            }
        }
        for id in registeredTaskProviderIDs.subtracting(currentTaskIDs) { taskService.unregisterProvider(id:id) }
        registeredTaskProviderIDs=currentTaskIDs
        var currentAdapterIDs=Set<String>()
        for item in plugins.contributions("debugAdapters") {
            guard let id=item["id"] as? String else { continue }
            currentAdapterIDs.insert(id)
            debugService.registerAdapter(id:id) { [weak self] config,workspace,program in
                guard let self else { throw CancellationError() }
                return try await self.resolvePluginAdapter(id:id,configuration:config,workspace:workspace,program:program)
            }
        }
        for id in registeredAdapterIDs.subtracting(currentAdapterIDs) { debugService.unregisterAdapter(id:id) }
        registeredAdapterIDs=currentAdapterIDs
        let currentLanguageIDs=Set(plugins.contributions("languageServers").compactMap{$0["id"] as? String})
        let removedLanguages=registeredLanguageServerIDs.subtracting(currentLanguageIDs)
        registeredLanguageServerIDs.formIntersection(currentLanguageIDs)
        if !removedLanguages.isEmpty {
            Task { for id in removedLanguages { await languages.unregisterServer(id:id) }; if let doc=activeDocument { connectLanguage(doc) } }
        }
        editor.send("configure",payload:settings.editorConfiguration())
    }
    func resolvePluginTask(id: String, kind: String, context: TaskProviderContext) async throws -> ResolvedTaskPlan {
        let result=try await plugins.invokeProvider(kind:kind,id:id,arguments:["runId":context.runID,"taskId":context.taskID,"workspaceId":context.workspace.path,"workspaceRoot":context.workspace.path,"action":context.request.action,"target":context.request.target as Any? ?? NSNull(),"buildConfiguration":context.request.buildConfiguration ?? "debug","options":context.request.options?.mapValues(\.any) ?? [:]],workspace:context.workspace)
        guard let plan=result as? [String:Any] else { throw PluginError.unavailable("Provider \(id) did not return a task plan") }
        let nodes=plan["processes"] as? [[String:Any]] ?? plan["nodes"] as? [[String:Any]] ?? []
        var processes:[TaskProcessSpecification]=[]
        for node in nodes {
            guard let executable=(node["executable"] ?? node["command"]) as? String else { continue }
            var environment=context.environment; environment.merge(node["env"] as? [String:String] ?? [:]){_,new in new}
            let cwd=URL(fileURLWithPath:node["cwd"] as? String ?? context.workspace.path)
            let resolved=try TaskService.findExecutable(executable,environment:environment) ?? executable
            processes.append(TaskProcessSpecification(executable:resolved,arguments:node["args"] as? [String] ?? node["arguments"] as? [String] ?? [],directory:cwd,environment:environment,usePTY:node["output"] as? String=="pty"))
        }
        guard !processes.isEmpty else { throw PluginError.unavailable("Provider \(id) returned no executable tasks") }
        let artifacts=(plan["artifacts"] as? [[String:Any]] ?? []).compactMap { item -> (role:String,kind:String,url:URL)? in
            guard let uri=(item["uri"] ?? item["path"]) as? String else { return nil }; return (item["role"] as? String ?? "executable",item["kind"] as? String ?? "executable",uri.hasPrefix("file:") ? URL(string:uri)!:URL(fileURLWithPath:uri,relativeTo:context.workspace))
        }
        return ResolvedTaskPlan(processes:processes,artifactPaths:artifacts,resourceKeys:plan["resourceKeys"] as? [String] ?? [])
    }
    func resolvePluginAdapter(id: String, configuration: LaunchConfiguration, workspace: URL, program: String?) async throws -> DebugAdapterDescriptor {
        let raw=try JSONSerialization.jsonObject(with:JSONEncoder().encode(configuration))
        let result=try await plugins.invokeProvider(kind:"debugAdapter",id:id,arguments:["configuration":raw,"program":program as Any? ?? NSNull(),"workspaceRoot":workspace.path],workspace:workspace)
        guard let descriptor=result as? [String:Any],let transport=descriptor["transport"] as? [String:Any] else { throw PluginError.unavailable("Adapter provider returned no transport") }
        let arguments=descriptor["configuration"] as? [String:Any] ?? descriptor["arguments"] as? [String:Any] ?? [:]
        if transport["kind"] as? String=="tcp",let port=transport["port"] as? Int { return DebugAdapterDescriptor(transport:.tcp(host:transport["host"] as? String ?? "127.0.0.1",port:UInt16(clamping:port)),arguments:arguments) }
        guard let executable=transport["executable"] as? String else { throw PluginError.unavailable("Adapter executable is missing") }
        var environment=LanguageServerLocator.toolEnvironment
        environment.merge(transport["env"] as? [String:String] ?? [:]){_,new in new}
        return DebugAdapterDescriptor(transport:.stdio(RPCProcessConfiguration(executable:URL(fileURLWithPath:executable),arguments:transport["args"] as? [String] ?? [],workingDirectory:workspace,environment:environment)),arguments:arguments)
    }
    func preparePluginLanguage(_ language: String) async throws {
        guard let item=plugins.contributions("languageServers").first(where:{($0["languageIds"] as? [String] ?? []).contains(language)}),let id=item["id"] as? String else { return }
        let response=try await plugins.invokeProvider(kind:"languageServer",id:id,arguments:["workspaceRoot":root.path,"languageId":language],workspace:root)
        guard let result=response as? [String:Any],let executable=result["executable"] as? String else { throw PluginError.unavailable("Language provider \(id) did not return an executable") }
        var environment=LanguageServerLocator.toolEnvironment
        environment.merge(result["env"] as? [String:String] ?? [:]){_,new in new}
        let descriptor=LanguageServerDescriptor(kind:.custom,executable:URL(fileURLWithPath:executable),arguments:result["args"] as? [String] ?? [],environment:environment,initializationOptions:result["initializationOptions"] as? [String:Any] ?? [:],settings:result["settings"] as? [String:Any] ?? [:],id:id)
        await languages.registerServer(descriptor,languageIDs:item["languageIds"] as? [String] ?? [language])
        registeredLanguageServerIDs.insert(id)
    }
    func pluginHostRequest(_ method: String, params: [String:Any]) async throws -> Any {
        let context=params["context"] as? [String:Any] ?? [:]
        let pluginRoot=(context["rootPath"] as? String).map{URL(fileURLWithPath:$0)} ?? root
        switch method {
        case "host/documents/read":
            try await editor.flush()
            let rawURI=params["uri"] as? String ?? ""
            guard let doc=rawURI.isEmpty ? activeDocument:documents.first(where:{$0.url?.absoluteString==rawURI || "untitled:\($0.id)"==rawURI}) else { throw PluginError.unavailable("No document is open") }
            var range:NSRange?
            if let raw=params["range"] as? [String:Int],let from=raw["from"],let to=raw["to"],to>=from,from>=0 { range=NSRange(location:from,length:to-from) }
            if range==nil,doc.length>1024*1024 { throw PluginError.unavailable("Request a document range for files larger than 1 MiB") }
            var result:[String:Any] = ["uri":doc.url?.absoluteString ?? "untitled:\(doc.id)","version":doc.version,"text":doc.substring(range),"selection":["from":doc.selection.location,"to":NSMaxRange(doc.selection)]]
            if let range { result["range"]=["from":range.location,"to":NSMaxRange(range)] }
            return result
        case "host/documents/applyEdit":
            try await editor.flush()
            let edits=params["edits"] as? [[String:Any]] ?? []
            for edit in edits { guard let uri=edit["uri"] as? String,let version=edit["version"] as? Int,let doc=documents.first(where:{$0.url?.absoluteString==uri || "untitled:\($0.id)"==uri}),doc.version==version else { return ["applied":false,"rejections":["Document version changed"]] } }
            for edit in edits { let uri=edit["uri"] as! String; let doc=documents.first(where:{$0.url?.absoluteString==uri || "untitled:\($0.id)"==uri})!; _=try await editor.call("applyEdits",payload:["id":doc.id,"version":doc.version,"changes":edit["changes"] as? [[String:Any]] ?? []]) }
            return ["applied":true]
        case "host/settings/read":
            let key=params["key"] as? String ?? ""; return settings.values[key] ?? params["defaultValue"] ?? NSNull()
        case "host/commands/execute":
            if let id=params["command"] as? String { execute(id,args:params["args"]) }; return NSNull()
        case "host/tasks/run":
            if let id=params["taskId"] as? String { let result=try await taskService.run(taskID:id,currentFile:activeDocument?.url,device:selectedDevice.isEmpty ? nil:selectedDevice); return ["runId":result.runID,"exitCode":result.exitCode] }
            guard let command=params["command"] as? String else { throw PluginError.unavailable("A taskId or command is required") }
            let task=WorkspaceTask(id:"plugin.command",label:"Extension Task",command:command,args:params["args"] as? [String] ?? [],cwd:params["cwd"] as? String ?? pluginRoot.path)
            let result=try await taskService.run(task:task); return ["runId":result.runID,"exitCode":result.exitCode]
        case "host/process/run":
            guard let command=(params["executable"] ?? params["command"]) as? String else{throw PluginError.unavailable("Process executable is missing")}
            var environment=LanguageServerLocator.toolEnvironment
            environment.merge(params["env"] as? [String:String] ?? [:]){_,new in new}
            guard let executable=try TaskService.findExecutable(command,environment:environment) else{throw PluginError.unavailable("Executable not found: \(command)")}
            let process=TaskProcess(),identifier=UUID().uuidString
            pluginProcesses[identifier]=process
            let timeout=max(1,min(params["timeoutMs"] as? Int ?? 30000,1_800_000))
            let timer=Task{try? await Task.sleep(nanoseconds:UInt64(timeout)*1_000_000);if !Task.isCancelled{process.cancel()}}
            defer{timer.cancel();pluginProcesses.removeValue(forKey:identifier)}
            let directory=(params["cwd"] as? String).map{path in path.hasPrefix("/") ? URL(fileURLWithPath:path):pluginRoot.appendingPathComponent(path)} ?? pluginRoot
            let result=try await process.run(TaskProcessSpecification(executable:executable,arguments:params["args"] as? [String] ?? [],directory:directory,environment:environment))
            return ["exitCode":result.exitCode,"stdout":result.output,"output":result.output,"handle":identifier]
        case "host/workspace/findFiles":
            let query=params["query"] as? String ?? ""; let start=Int(params["cursor"] as? String ?? "0") ?? 0
            let matches=fileIndex.filter{query.isEmpty || $0.path.localizedCaseInsensitiveContains(query)}; let end=min(start+200,matches.count)
            return ["items":start<end ? matches[start..<end].map(\.absoluteString):[],"cursor":end<matches.count ? String(end):NSNull()] as [String:Any]
        case "host/workspace/fs/read", "host/workspace/fs/write", "host/workspace/fs/stat":
            guard let path=params["path"] as? String else { throw PluginError.unavailable("File path is missing") }
            let url=(path.hasPrefix("/") ? URL(fileURLWithPath:path):pluginRoot.appendingPathComponent(path)).standardizedFileURL
            if method.hasSuffix("read") { let data=try Data(contentsOf:url); guard data.count<=1024*1024 else { throw PluginError.unavailable("File is larger than the 1 MiB read limit") }; return ["text":String(decoding:data,as:UTF8.self)] }
            if method.hasSuffix("write") { if documents.contains(where:{$0.url==url}) { throw PluginError.unavailable("Use documents.applyEdit for an open document") }; try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true); try Data((params["text"] as? String ?? "").utf8).write(to:url,options:.atomic); refreshFiles(); return ["written":true] }
            let values=try url.resourceValues(forKeys:[.isDirectoryKey,.fileSizeKey]); return ["directory":values.isDirectory ?? false,"size":values.fileSize ?? 0]
        default: throw PluginError.unavailable("Host method \(method) is not available")
        }
    }
}

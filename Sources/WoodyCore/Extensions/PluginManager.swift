import Foundation
import Combine

public struct PluginCommand: Identifiable {
    public let id: String
    public let title: String
    public let category: String
    public let pluginID: String
    public let when: String?
    public init(id: String, title: String, category: String = "Extensions", pluginID: String, when: String? = nil) {
        self.id = id; self.title = title; self.category = category; self.pluginID = pluginID; self.when = when
    }
}

public struct InstalledPlugin: Identifiable {
    public let id: String
    public let name: String
    public let version: String
    public let runtime: String
    public let directory: URL
    public var state: String
    public var lastError: String?
    public var enabled: Bool
    public let manifest: [String: Any]
}

public enum PluginError: LocalizedError {
    case invalidManifest(String), unavailable(String), unknownCommand(String), staleInstance
    public var errorDescription: String? {
        switch self {
        case .invalidManifest(let reason): return "Invalid plugin: \(reason)"
        case .unavailable(let reason): return reason
        case .unknownCommand(let id): return "No extension registered command \(id)"
        case .staleInstance: return "The extension instance has stopped."
        }
    }
}

/// Lazy Go / QuickJS extension host. Declarative contributions never launch a process.
@MainActor public final class PluginManager: ObservableObject {
    @Published public private(set) var plugins: [InstalledPlugin] = []
    @Published public private(set) var commands: [PluginCommand] = []
    public var onHostRequest: ((String, [String: Any]) async throws -> Any)?
    public var onOutput: ((String, String) -> Void)?
    public var onContributionsChanged: (() -> Void)?
    public var onBarItemsChanged: (() -> Void)?
    public var helperExecutable: URL?
    public let userDirectory: URL

    private struct Instance {
        let id: String
        let pluginID: String
        let generation: String
        let workspaceID: String
        let root: URL
        let connectionKey: String
    }
    private struct Registration {
        let id: String
        let kind: String
        let contributionID: String
        let handlerID: String
        let pluginID: String
        let instanceID: String
        let metadata: [String: Any]
    }
    private var instances: [String: Instance] = [:]
    private var connections: [String: JSONRPCProcess] = [:]
    private var registrations: [String: Registration] = [:]
    private var activations: [String: Task<Void, Error>] = [:]
    private var idleTasks: [String: Task<Void, Never>] = [:]
    private var inFlight: [String: Int] = [:]
    private var discoveredDirectories: [URL] = []
    private var disabled: Set<String>
    private var barDeclarations: [PluginBarItem] = []
    private var barOverrides: [String: [PluginBarItem.Key: PluginBarItem]] = [:]

    public func barItems(in workspace: URL) -> [PluginBarItem] {
        let overrides = barOverrides[workspace.standardizedFileURL.path] ?? [:]
        return barDeclarations.map { overrides[$0.key] ?? $0 }
    }

    private func clearBarOverrides(for pluginID: String, workspaceID: String? = nil) {
        for workspace in Array(barOverrides.keys) where workspaceID == nil || workspace == workspaceID {
            barOverrides[workspace] = barOverrides[workspace]?.filter { $0.key.pluginID != pluginID }
        }
        onBarItemsChanged?()
    }

    public var activeProcessIDs: [Int32] { Array(Set(connections.values.compactMap(\.pid))).sorted() }
    public var activeInstanceCount: Int { instances.count }

    public init(helperExecutable: URL? = nil, userDirectory: URL? = nil) {
        self.helperExecutable = helperExecutable
        self.userDirectory = userDirectory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Woody/Extensions", isDirectory: true)
        self.disabled = Set(UserDefaults.standard.stringArray(forKey: "Woody.disabledPlugins") ?? [])
        try? FileManager.default.createDirectory(at: self.userDirectory, withIntermediateDirectories: true)
    }

    public func discover(directories: [URL]) {
        discoveredDirectories = directories
        var found: [String: InstalledPlugin] = [:]
        for directory in directories + [userDirectory] {
            var candidates = [directory]
            if let children = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) { candidates += children }
            for candidate in candidates {
                let manifestURL = candidate.appendingPathComponent("woody-plugin.json")
                guard FileManager.default.fileExists(atPath: manifestURL.path) else { continue }
                do {
                    let plugin = try Self.readPlugin(directory: candidate)
                    var updated = plugin
                    updated.enabled = !disabled.contains(plugin.id)
                    updated.state = updated.enabled ? (plugin.runtime == "declarative" ? "declarative" : (instances.values.contains(where: { $0.pluginID == plugin.id }) ? "active" : "inactive")) : "disabled"
                    found[plugin.id] = updated
                } catch { onOutput?(candidate.lastPathComponent, error.localizedDescription + "\n") }
            }
        }
        let retained = Set(plugins.compactMap { previous -> String? in
            guard let current = found[previous.id], current.enabled, previous.directory == current.directory,
                  NSDictionary(dictionary: previous.manifest).isEqual(to: current.manifest) else { return nil }
            return previous.id
        })
        barOverrides = barOverrides.mapValues { $0.filter { retained.contains($0.key.pluginID) } }
        plugins = found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        rebuildContributions()
    }

    public func contributions(_ kind: String) -> [[String: Any]] {
        plugins.filter(\.enabled).flatMap { plugin -> [[String: Any]] in
            let contribution = plugin.manifest["contributes"] as? [String: Any] ?? [:]
            return (contribution[kind] as? [[String: Any]] ?? []).map { item in
                var item = item
                item["pluginID"] = plugin.id
                item["packagePath"] = plugin.directory.path
                return item
            }
        }
    }

    public func activate(id: String, workspace: URL) async throws {
        guard let plugin = plugins.first(where: { $0.id == id }), plugin.enabled, !disabled.contains(id) else { throw PluginError.unavailable("Extension \(id) is disabled or missing") }
        if plugin.runtime == "declarative" { update(id, state: "declarative"); return }
        let activationKey = "\(id)|\(workspace.standardizedFileURL.path)"
        if let pending = activations[activationKey] { return try await pending.value }
        if instances.values.contains(where: { $0.pluginID == id && $0.root.standardizedFileURL == workspace.standardizedFileURL }) { return }
        let operation = Task { @MainActor [weak self] in
            guard let self else { throw PluginError.staleInstance }
            self.update(id, state: "activating")
            let key = plugin.runtime == "quickjs" ? "quickjs" : "go:\(activationKey)"
            do {
                let connection = try await self.connection(for: plugin, key: key)
                try Task.checkCancellation()
                let instance = Instance(id: UUID().uuidString, pluginID: id, generation: UUID().uuidString,
                                        workspaceID: workspace.standardizedFileURL.path,
                                        root: workspace, connectionKey: key)
                self.instances[instance.id] = instance
                var parameters = self.context(for: instance)
                parameters["pluginId"] = id
                parameters["packagePath"] = plugin.directory.path
                parameters["entry"] = (plugin.manifest["runtime"] as? [String: Any])?["entry"] ?? ""
                _ = try await connection.request("plugin/activate", params: parameters, timeout: 15)
                try Task.checkCancellation()
                self.update(id, state: "active")
                self.scheduleIdle(instance.id)
            } catch {
                let failed = self.instances.values.filter { $0.pluginID == id && $0.root.standardizedFileURL == workspace.standardizedFileURL }.map(\.id)
                for instanceID in failed { self.instances.removeValue(forKey: instanceID) }
                self.registrations = self.registrations.filter { !failed.contains($0.value.instanceID) }
                if !self.instances.values.contains(where: { $0.connectionKey == key }) { self.connections.removeValue(forKey: key)?.stop() }
                if Task.isCancelled { self.update(id, state: self.disabled.contains(id) ? "disabled" : "inactive") }
                else { self.update(id, state: "failed", error: error.localizedDescription) }
                self.clearBarOverrides(for: id, workspaceID: workspace.standardizedFileURL.path)
                throw error
            }
        }
        activations[activationKey] = operation
        defer { activations[activationKey] = nil }
        try await operation.value
    }

    public func execute(command: String, arguments: Any? = nil, workspace: URL) async throws -> Any {
        guard let owner = commands.first(where: { $0.id == command }) else { throw PluginError.unknownCommand(command) }
        try await activate(id: owner.pluginID, workspace: workspace)
        guard let registration = registrations.values.first(where: { $0.kind == "command" && $0.contributionID == command && instances[$0.instanceID]?.root.standardizedFileURL == workspace.standardizedFileURL }) else {
            throw PluginError.unavailable("Extension \(owner.pluginID) did not register a handler for \(command)")
        }
        return try await invoke(registration, arguments: arguments)
    }

    public func invokeProvider(kind: String, id: String, arguments: Any, workspace: URL) async throws -> Any {
        let plural = ["languageServer": "languageServers", "taskProvider": "taskProviders", "buildProvider": "buildProviders", "debugAdapter": "debugAdapters", "toolchain": "toolchains", "deviceProvider": "deviceProviders", "view": "views"][kind] ?? kind
        if let owner = contributions(plural).first(where: { ($0["id"] as? String) == id })?["pluginID"] as? String {
            try await activate(id: owner, workspace: workspace)
        }
        guard let registration = registrations.values.first(where: { $0.kind == kind && $0.contributionID == id && instances[$0.instanceID]?.root.standardizedFileURL == workspace.standardizedFileURL }) else {
            throw PluginError.unavailable("No extension registered \(kind) \(id)")
        }
        return try await invoke(registration, arguments: arguments)
    }

    public func activateForLanguage(_ language: String, workspace: URL) async {
        for plugin in plugins where plugin.enabled {
            let events = plugin.manifest["activationEvents"] as? [[String: Any]] ?? []
            if events.contains(where: { ($0["on"] as? String) == "language" && ($0["languageId"] as? String) == language }) {
                do { try await activate(id: plugin.id, workspace: workspace) } catch { onOutput?(plugin.id, error.localizedDescription + "\n") }
            }
        }
    }

    public func deactivate(id: String) async {
        let pending = activations.filter { $0.key.hasPrefix(id + "|") }.map(\.value)
        for task in pending { task.cancel() }
        for task in pending { _ = await task.result }
        for instance in instances.values.filter({ $0.pluginID == id }) { await deactivateInstance(instance) }
        clearBarOverrides(for: id)
    }

    private func deactivateInstance(_ instance: Instance) async {
        idleTasks.removeValue(forKey: instance.id)?.cancel()
        update(instance.pluginID, state: "deactivating")
        if let connection = connections[instance.connectionKey] {
            _ = try? await connection.request("plugin/deactivate", params: context(for: instance), timeout: 2)
        }
        instances.removeValue(forKey: instance.id)
        registrations = registrations.filter { $0.value.instanceID != instance.id }
        if !instances.values.contains(where: { $0.connectionKey == instance.connectionKey }) {
            connections.removeValue(forKey: instance.connectionKey)?.stop()
        }
        update(instance.pluginID, state: disabled.contains(instance.pluginID) ? "disabled" : (instances.values.contains(where: { $0.pluginID == instance.pluginID }) ? "active" : "inactive"))
        onContributionsChanged?()
    }

    public func setEnabled(_ enabled: Bool, id: String) async {
        if enabled { disabled.remove(id) } else { disabled.insert(id); await deactivate(id: id) }
        UserDefaults.standard.set(Array(disabled), forKey: "Woody.disabledPlugins")
        if let index = plugins.firstIndex(where: { $0.id == id }) { plugins[index].enabled = enabled; plugins[index].state = enabled ? "inactive" : "disabled" }
        rebuildContributions()
    }

    @discardableResult public func install(directory: URL) async throws -> String {
        let plugin = try Self.readPlugin(directory: directory)
        await deactivate(id: plugin.id)
        let destination = userDirectory.appendingPathComponent(plugin.id, isDirectory: true)
        if destination.standardizedFileURL != directory.standardizedFileURL {
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.copyItem(at: directory, to: destination)
        }
        discover(directories: discoveredDirectories)
        return plugin.id
    }

    public func uninstall(id: String) async throws {
        guard let plugin = plugins.first(where: { $0.id == id }) else { return }
        guard plugin.directory.deletingLastPathComponent().standardizedFileURL == userDirectory.standardizedFileURL else {
            throw PluginError.unavailable("Built-in extensions can be disabled; only user-installed extensions can be removed.")
        }
        await deactivate(id: id)
        try FileManager.default.removeItem(at: plugin.directory)
        disabled.remove(id)
        UserDefaults.standard.set(Array(disabled), forKey: "Woody.disabledPlugins")
        discover(directories: discoveredDirectories)
    }

    public func shutdown() async {
        let pending = Array(activations.values)
        for task in pending { task.cancel() }
        for task in pending { _ = await task.result }
        for instance in Array(instances.values) { await deactivateInstance(instance) }
        for connection in connections.values { connection.stop() }
        connections.removeAll()
        barOverrides.removeAll()
        onBarItemsChanged?()
    }

    public func documentChanged(_ summary: [String: Any]) {
        for registration in registrations.values where registration.kind == "documentSubscription" {
            Task { _ = try? await invoke(registration, arguments: summary) }
        }
    }

    private func invoke(_ registration: Registration, arguments: Any?) async throws -> Any {
        guard let instance = instances[registration.instanceID],
              let connection = connections[instance.connectionKey] else { throw PluginError.staleInstance }
        idleTasks.removeValue(forKey: instance.id)?.cancel()
        inFlight[instance.id, default: 0] += 1
        defer { inFlight[instance.id, default: 1] -= 1; scheduleIdle(instance.id) }
        do {
            return try await connection.request("plugin/invoke", params: ["handlerId": registration.handlerID,
                "arguments": arguments ?? NSNull(), "context": context(for: instance)], timeout: 1800)
        } catch {
            if case RPCError.remote(let code, _, _) = error, code == -32012 {
                await deactivateInstance(instance)
                clearBarOverrides(for: instance.pluginID, workspaceID: instance.workspaceID)
                update(registration.pluginID, state: "failed", error: error.localizedDescription)
            }
            throw error
        }
    }

    private func connection(for plugin: InstalledPlugin, key: String) async throws -> JSONRPCProcess {
        if let connection = connections[key] { return connection }
        let executable: URL
        if plugin.runtime == "quickjs" {
            guard let helperExecutable, FileManager.default.isExecutableFile(atPath: helperExecutable.path) else {
                throw PluginError.unavailable("QuickJS helper is missing. Rebuild the Woody application bundle.")
            }
            executable = helperExecutable
        } else {
            let runtime = plugin.manifest["runtime"] as? [String: Any] ?? [:]
            let entrypoints = runtime["entrypoints"] as? [String: String] ?? [:]
            #if arch(arm64)
            let arch = "darwin-arm64"
            #else
            let arch = "darwin-x86_64"
            #endif
            guard let path = entrypoints[arch] else { throw PluginError.unavailable("\(plugin.name) has no \(arch) executable") }
            executable = plugin.directory.appendingPathComponent(path)
            guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw PluginError.unavailable("Extension executable is missing: \(executable.path)") }
        }
        let connection = JSONRPCProcess(configuration: RPCProcessConfiguration(executable: executable, arguments: [], workingDirectory: plugin.directory, environment: nil))
        connection.onRequest = { [weak self] method, value in
            guard let self else { throw PluginError.staleInstance }
            return try await self.handleRequest(method, value: value, connectionKey: key)
        }
        connection.onNotification = { [weak self] method, value in
            Task { @MainActor in
                guard let self else { return }
                _ = try? await self.handleRequest(method, value: value, connectionKey: key)
            }
        }
        connection.onStderr = { [weak self] line in Task { @MainActor in self?.onOutput?(plugin.id, line) } }
        connection.onExit = { [weak self, weak connection] code in
            Task { @MainActor in
                guard let self, let connection, self.connections[key] === connection else { return }
                self.connections.removeValue(forKey: key)
                for instance in self.instances.values.filter({ $0.connectionKey == key }) {
                    self.instances.removeValue(forKey: instance.id)
                    self.registrations = self.registrations.filter { $0.value.instanceID != instance.id }
                    self.update(instance.pluginID, state: "failed", error: "Extension host exited (\(code))")
                    self.clearBarOverrides(for: instance.pluginID, workspaceID: instance.workspaceID)
                }
            }
        }
        try connection.start()
        connections[key] = connection
        do {
            let reply = try await connection.request("host/initialize", params: ["protocolVersion": "1.0", "hostVersion": "0.1.0", "positionEncoding": "utf-16", "capabilities": ["commands", "documents", "tasks", "buildProviders", "debugAdapters", "views", "workbench"]], timeout: 10)
            guard let response = reply as? [String: Any], response["protocolVersion"] as? String == "1.0" else { throw PluginError.unavailable("Extension host uses an incompatible protocol") }
            try connection.notify("host/initialized")
            return connection
        } catch { connections.removeValue(forKey: key)?.stop(); throw error }
    }

    private func handleRequest(_ method: String, value: Any?, connectionKey: String) async throws -> Any {
        let parameters = value as? [String: Any] ?? [:]
        let context = parameters["context"] as? [String: Any] ?? parameters
        let instanceID = context["instanceId"] as? String ?? ""
        guard let instance = instances[instanceID], instance.connectionKey == connectionKey,
              context["generation"] as? String == instance.generation else { throw PluginError.staleInstance }
        let pluginID = instance.pluginID
        switch method {
        case "host/workbench/updateItem":
            guard !disabled.contains(pluginID), let id = parameters["id"] as? String,
                  let location = parameters["location"] as? String, let patch = parameters["changes"] as? [String: Any],
                  let base = barDeclarations.first(where: { $0.key.pluginID == pluginID && $0.key.location == location && $0.key.id == id }) else {
                throw PluginError.unavailable("Unknown workbench item for \(pluginID)")
            }
            var item = barOverrides[instance.workspaceID]?[base.key] ?? base
            try item.apply(patch)
            barOverrides[instance.workspaceID, default: [:]][base.key] = item
            if inFlight[instanceID, default: 0] == 0 { scheduleIdle(instanceID) }
            onBarItemsChanged?()
            return NSNull()
        case "host/register":
            guard let kind = parameters["kind"] as? String, let id = parameters["id"] as? String,
                  let handler = parameters["handlerId"] as? String,
                  id == pluginID || id.hasPrefix(pluginID + ".") || kind == "documentSubscription" else {
                throw PluginError.invalidManifest("Handler id must belong to its extension")
            }
            let registrationID = UUID().uuidString
            registrations[registrationID] = Registration(id: registrationID, kind: kind, contributionID: id,
                handlerID: handler, pluginID: pluginID, instanceID: instanceID,
                metadata: parameters["metadata"] as? [String: Any] ?? [:])
            onContributionsChanged?()
            return ["registrationId": registrationID]
        case "host/unregister":
            if let id = parameters["registrationId"] as? String, registrations[id]?.instanceID == instanceID { registrations.removeValue(forKey: id) }
            return NSNull()
        case "host/output/append":
            onOutput?(pluginID, parameters["text"] as? String ?? "")
            return NSNull()
        default:
            guard let onHostRequest else { throw PluginError.unavailable("The application does not provide \(method)") }
            return try await onHostRequest(method, parameters)
        }
    }

    private func scheduleIdle(_ id: String) {
        idleTasks[id]?.cancel()
        idleTasks[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard !Task.isCancelled, let self, self.inFlight[id, default: 0] == 0, let instance = self.instances[id] else { return }
            await self.deactivateInstance(instance)
        }
    }

    private func context(for instance: Instance) -> [String: Any] {
        ["instanceId": instance.id, "generation": instance.generation, "workspaceId": instance.workspaceID, "rootPath": instance.root.path]
    }

    private func rebuildContributions() {
        commands = plugins.filter(\.enabled).flatMap { plugin -> [PluginCommand] in
            let contributions = plugin.manifest["contributes"] as? [String: Any] ?? [:]
            return (contributions["commands"] as? [[String: Any]] ?? []).compactMap { command -> PluginCommand? in
                guard let id = command["id"] as? String, let title = command["title"] as? String else { return nil }
                return PluginCommand(id: id, title: title, category: command["category"] as? String ?? plugin.name, pluginID: plugin.id, when: command["when"] as? String)
            }
        }
        var seen = Set<PluginBarItem.Key>()
        barDeclarations = contributions("menus").compactMap { menu in
            let id = menu["command"] as? String
            let title = id.flatMap { id in commands.first(where: { $0.id == id })?.title }
            guard let owner = menu["pluginID"] as? String,
                  let item = PluginBarItem(menu, pluginID: owner, commandTitle: title), seen.insert(item.key).inserted else { return nil }
            return item
        }.sorted { ($0.order, $0.key.pluginID, $0.key.id) < ($1.order, $1.key.pluginID, $1.key.id) }
        onContributionsChanged?()
    }

    private func update(_ id: String, state: String, error: String? = nil) {
        if let index = plugins.firstIndex(where: { $0.id == id }) { plugins[index].state = state; plugins[index].lastError = error }
        if let error { onOutput?(id, error + "\n") }
    }

    private static func readPlugin(directory: URL) throws -> InstalledPlugin {
        let data = try Data(contentsOf: directory.appendingPathComponent("woody-plugin.json"))
        guard let manifest = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = manifest["id"] as? String, id.range(of: "^[a-z][a-z0-9-]*(\\.[a-z][a-z0-9-]*)+$", options: .regularExpression) != nil,
              let name = manifest["name"] as? String, let version = manifest["version"] as? String,
              manifest["apiVersion"] as? String == "1.0",
              let runtime = manifest["runtime"] as? [String: Any], let kind = runtime["kind"] as? String,
              ["declarative", "quickjs", "go"].contains(kind) else { throw PluginError.invalidManifest(directory.lastPathComponent) }
        if kind == "quickjs" {
            guard let entry = runtime["entry"] as? String, FileManager.default.fileExists(atPath: directory.appendingPathComponent(entry).path) else { throw PluginError.invalidManifest("QuickJS entry is missing") }
        }
        return InstalledPlugin(id: id, name: name, version: version, runtime: kind, directory: directory, state: "inactive", lastError: nil, enabled: true, manifest: manifest)
    }
}

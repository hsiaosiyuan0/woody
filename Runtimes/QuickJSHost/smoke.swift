import Foundation

@main struct ExtensionSmoke {
    @MainActor static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath)
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("woody-plugin-smoke-\(UUID().uuidString)")
        let manager = PluginManager(helperExecutable: root.appendingPathComponent(".build/tools/woody-quickjs-host"), userDirectory: temporary.appendingPathComponent("UserExtensions"))
        var text = "hello 🙂\n"
        var version = 1
        let uri = root.appendingPathComponent("scratch.swift").absoluteString
        manager.onOutput = { plugin, line in print("[\(plugin)] \(line.trimmingCharacters(in: .newlines))") }
        manager.onHostRequest = { method, params in
            switch method {
            case "host/documents/read":
                var content = text
                if let range = params["range"] as? [String: Int], let from = range["from"], let to = range["to"] {
                    content = (text as NSString).substring(with: NSRange(location: from, length: to - from))
                }
                return ["uri": uri, "version": version, "text": content, "selection": ["from": 0, "to": 5]]
            case "host/documents/applyEdit":
                guard let edit = (params["edits"] as? [[String: Any]])?.first,
                      edit["version"] as? Int == version,
                      let changes = edit["changes"] as? [[String: Any]] else { return ["applied": false] }
                let buffer = NSMutableString(string: text)
                for change in changes.reversed() {
                    let from = change["from"] as! Int, to = change["to"] as! Int
                    buffer.replaceCharacters(in: NSRange(location: from, length: to - from), with: change["insert"] as! String)
                }
                text = buffer as String; version += 1
                return ["applied": true]
            case "host/settings/read": return params["defaultValue"] ?? NSNull()
            default: throw PluginError.unavailable("Unexpected smoke Host API \(method)")
            }
        }
        manager.discover(directories: [root.appendingPathComponent("Extensions")])
        guard manager.plugins.count >= 2 else { fatalError("Built-in plugins missing") }
        guard manager.activeProcessIDs.isEmpty, !manager.contributions("themes").isEmpty else { fatalError("Declarative themes must load without launching a process") }
        _ = try await manager.execute(command: "woody.quickjs-tools.uppercase", workspace: root)
        guard text == "HELLO 🙂\n", version == 2 else { fatalError("QuickJS versioned edit failed") }
        _ = try await manager.execute(command: "woody.quickjs-tools.insertHeader", workspace: root)
        guard text.hasPrefix("// Created with Woody\n"), version == 3 else { fatalError("QuickJS async Host API failed") }
        _ = try await manager.execute(command: "woody.go-tools.insertTimestamp", workspace: root)
        guard version == 4 else { fatalError("Go versioned edit failed") }
        let result = try await manager.execute(command: "woody.go-tools.documentStats", workspace: root)
        guard (result as? [String: Any])?["lines"] as? Int == 3 else { fatalError("Go result decoding failed") }

        let budgetPlugin = temporary.appendingPathComponent("budget-source")
        try FileManager.default.createDirectory(at: budgetPlugin, withIntermediateDirectories: true)
        let manifest: [String: Any] = ["id": "woody.budget-test", "name": "Budget fixture", "version": "0.1.0", "apiVersion": "1.0",
            "runtime": ["kind": "quickjs", "entry": "main.mjs"], "contributes": ["commands": [["id": "woody.budget-test.spin", "title": "Spin"]]]]
        try JSONSerialization.data(withJSONObject: manifest).write(to: budgetPlugin.appendingPathComponent("woody-plugin.json"))
        try "import {commands} from 'woody:host'; export async function activate() { await commands.register('woody.budget-test.spin', () => { while(true) {} }); }".write(to: budgetPlugin.appendingPathComponent("main.mjs"), atomically: true, encoding: .utf8)
        _ = try await manager.install(directory: budgetPlugin)
        do { _ = try await manager.execute(command: "woody.budget-test.spin", workspace: root); fatalError("Unbounded plugin execution was not interrupted") }
        catch { guard error.localizedDescription.contains("50ms") else { throw error } }
        guard manager.plugins.first(where: { $0.id == "woody.budget-test" })?.state == "failed" else { fatalError("Runtime fault state was not surfaced") }
        _ = try await manager.execute(command: "woody.quickjs-tools.insertHeader", workspace: root)
        guard version == 5 else { fatalError("An isolated plugin fault stopped unrelated QuickJS instances") }
        let secondWorkspace = temporary.appendingPathComponent("SecondWorkspace")
        try FileManager.default.createDirectory(at: secondWorkspace, withIntermediateDirectories: true)
        try await manager.activate(id: "woody.quickjs-tools", workspace: secondWorkspace)
        guard manager.activeInstanceCount == 3, manager.activeProcessIDs.count == 2 else { fatalError("Workspace instances did not share the QuickJS helper") }
        try await manager.uninstall(id: "woody.budget-test")
        guard !manager.plugins.contains(where: { $0.id == "woody.budget-test" }) else { fatalError("User extension uninstall did not remove its metadata") }
        await manager.shutdown()
        guard manager.plugins.filter({ $0.id != "woody.budget-test" }).allSatisfy({ $0.state == "inactive" || $0.state == "declarative" }) else { fatalError("Plugin cleanup failed") }
        try? FileManager.default.removeItem(at: temporary)
        print("PASS: real QuickJS + Go, async RPC, versioned edits, 50ms interruption/isolation, shared helper across workspaces, install/uninstall, disposal and shutdown")
    }
}

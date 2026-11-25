// Real native TS integration: an npm spy proves the ATA setting changes server
// behavior, without installing or invoking Node. No mocks of the LSP server.
import Foundation

@main
struct WoodyTypeScriptNoNodeSmoke {
    static func main() async {
        do {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("woody-ts-ata-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let enabled = try await runCase(enabled: true, root: root)
            let disabled = try await runCase(enabled: false, root: root)
            let result: [String: Any] = ["nativeServer": "TypeScript 7.0.2", "positiveControlNpmCalls": enabled,
                                         "woodyDisabledNpmCalls": disabled, "passed": enabled > 0 && disabled == 0,
                                         "fixtureRoot": root.path]
            let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
            FileHandle.standardOutput.write(data); FileHandle.standardOutput.write(Data([10]))
            if enabled == 0 || disabled != 0 { exit(1) }
        } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
    }

    static func runCase(enabled: Bool, root: URL) async throws -> Int {
        let folder = root.appendingPathComponent(enabled ? "ata-enabled" : "ata-disabled")
        let spyDirectory = folder.appendingPathComponent("spy-bin")
        try FileManager.default.createDirectory(at: spyDirectory, withIntermediateDirectories: true)
        let log = folder.appendingPathComponent("npm-calls.txt")
        let spy = "#!/bin/sh\nprintf '%s\\n' \"$*\" >> \"$WOODY_NPM_SPY_LOG\"\nexit 77\n"
        for name in ["npm", "node", "npx"] {
            let file = spyDirectory.appendingPathComponent(name)
            try spy.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let config = "{\"compilerOptions\":{\"checkJs\":true},\"typeAcquisition\":{\"enable\":true,\"include\":[\"node\"]},\"include\":[\"*.js\"]}"
        try config.write(to: folder.appendingPathComponent("jsconfig.json"), atomically: true, encoding: .utf8)
        let file = folder.appendingPathComponent("main.js")
        let text = "const fs = require('fs');\nconst value = fs.readFileSync('example');\n"
        try text.write(to: file, atomically: true, encoding: .utf8)
        guard var descriptor = LanguageServerLocator().locate(.typescript, workspaceRoot: folder) else { throw LanguageServiceError.unavailable(.typescript) }
        descriptor.environment["PATH"] = spyDirectory.path + ":/usr/bin:/bin:/usr/sbin:/sbin"
        descriptor.environment["WOODY_NPM_SPY_LOG"] = log.path
        descriptor.settings = ["typescript": ["disableAutomaticTypeAcquisition": !enabled], "js/ts": ["tsserver": ["automaticTypeAcquisition": ["enabled": enabled]]]]
        descriptor.initializationOptions["userPreferences"] = descriptor.settings["js/ts"]
        let client = LSPClient(descriptor: descriptor, workspaceRoot: folder)
        try await client.start()
        do {
            try await client.openDocument(uri: file, languageID: "javascript", text: text, version: 1)
            _ = try? await client.request("textDocument/completion", params: ["textDocument": ["uri": file.absoluteString], "position": ["line": 1, "character": 17]])
            for _ in 0..<40 {
                if enabled && FileManager.default.fileExists(atPath: log.path) { break }
                try await Task.sleep(nanoseconds: 200_000_000)
            }
            await client.shutdown()
        } catch { await client.shutdown(); throw error }
        return (try? String(contentsOf: log, encoding: .utf8).split(separator: "\n").count) ?? 0
    }
}

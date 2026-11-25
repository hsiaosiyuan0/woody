// Compile with the Foundation-only Language/Transport sources; this runs actual
// installed servers. It never substitutes protocol mocks for language support.
import Foundation

@main
struct WoodyLanguageSmoke {
    static func main() async {
        let selected = CommandLine.arguments.dropFirst().isEmpty ? ["c", "cpp", "swift", "python", "go", "typescript"] : Array(CommandLine.arguments.dropFirst())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("woody-language-smoke-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var results = [[String: Any]]()
        for language in selected {
            let diagnostics = SmokeDiagnostics()
            let manager = LanguageServiceManager(onDiagnostics: { _, items, _ in diagnostics.set(items) }, onLog: { text in
                if text.localizedCaseInsensitiveContains("error") { FileHandle.standardError.write(Data(text.utf8)) }
            })
            var result: [String: Any] = ["language": language]
            do {
                let fixture = try createFixture(language, root: root)
                try await manager.openDocument(uri: fixture.file, languageID: language, text: fixture.text, version: 1, workspaceRoot: fixture.root)
                let position = fixture.reference
                let completion = try await manager.completion(uri: fixture.file, position: LSPPosition(line: position.line, character: position.character + 3))
                let completions = (completion as? [String: Any])?["items"] as? [Any] ?? completion as? [Any] ?? []
                result["completionCount"] = completions.count
                let definitions = try await manager.definition(uri: fixture.file, position: position)
                result["definitionCount"] = definitions.count
                let hover = try await manager.hover(uri: fixture.file, position: position)
                result["hover"] = !(hover is NSNull)
                do { result["formatEditCount"] = try await manager.format(uri: fixture.file).count }
                catch { result["formatError"] = error.localizedDescription }
                let renamed = try await manager.rename(uri: fixture.file, position: position, newName: "sumValues")
                let changes = renamed["changes"] as? [String: Any] ?? [:]
                let documentChanges = renamed["documentChanges"] as? [Any] ?? []
                result["renameFileCount"] = changes.count + documentChanges.count
                try await manager.changeDocument(uri: fixture.file, text: fixture.invalidText, version: 2)
                for _ in 0..<30 {
                    if diagnostics.items.contains(where: { $0.severity == 1 }) { break }
                    try await Task.sleep(nanoseconds: 200_000_000)
                }
                result["diagnosticCount"] = diagnostics.items.count
                result["errorCount"] = diagnostics.items.filter { $0.severity == 1 }.count
                result["passed"] = !completions.isEmpty && !definitions.isEmpty && !(hover is NSNull)
                    && (!changes.isEmpty || !documentChanges.isEmpty) && diagnostics.items.contains(where: { $0.severity == 1 })
            } catch { result["passed"] = false; result["error"] = error.localizedDescription }
            await manager.shutdown()
            results.append(result)
            if let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]) {
                FileHandle.standardOutput.write(data); FileHandle.standardOutput.write(Data([10]))
            }
        }
        let success = results.allSatisfy { $0["passed"] as? Bool == true }
        FileHandle.standardOutput.write(Data("Fixture root: \(root.path)\n".utf8))
        if !success { exit(1) }
    }

    struct Fixture { var root: URL; var file: URL; var text: String; var invalidText: String; var reference: LSPPosition }
    static func createFixture(_ language: String, root: URL) throws -> Fixture {
        let folder = root.appendingPathComponent(language)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name: String, text: String, invalid: String
        switch language {
        case "c":
            name = "main.c"; text = "int add(int a,int b){return a+b;}\nint main(void){return add(1,2);}\n"
            invalid = text + "int broken = missing_name;\n"
        case "cpp":
            name = "main.cpp"; text = "int add(int a,int b){return a+b;}\nint main(){return add(1,2);}\n"
            invalid = text + "int broken = missing_name;\n"
        case "swift":
            name = "main.swift"; text = "func add(_ a: Int,_ b: Int)->Int{return a+b}\nlet value = add(1,2)\nprint(value)\n"
            invalid = text + "let broken: Int = \"wrong\"\n"
        case "python":
            name = "main.py"; text = "def add(a,b):\n    return a+b\nvalue = add(1,2)\n"
            invalid = text + "print(missing_name)\n"
        case "go":
            name = "main.go"; text = "package main\nfunc add(a int,b int) int{return a+b}\nfunc main(){value:=add(1,2);_ = value}\n"
            invalid = text + "var broken = missing_name\n"
            try "module example.com/woody-smoke\n\ngo 1.26\n".write(to: folder.appendingPathComponent("go.mod"), atomically: true, encoding: .utf8)
        case "typescript":
            name = "main.ts"; text = "function add(a:number,b:number):number{return a+b}\nconst value = add(1,2);\n"
            invalid = text + "const broken: number = \"wrong\";\n"
            try "{\"compilerOptions\":{\"strict\":true,\"noEmit\":true},\"include\":[\"*.ts\"]}".write(to: folder.appendingPathComponent("tsconfig.json"), atomically: true, encoding: .utf8)
        default: throw LanguageServiceError.unsupported(language)
        }
        let file = folder.appendingPathComponent(name)
        try text.write(to: file, atomically: true, encoding: .utf8)
        let lines = text.components(separatedBy: "\n")
        let index = lines.indices.last { lines[$0].contains("add(1") }!
        let column = (lines[index] as NSString).range(of: "add(1").location + 1
        return Fixture(root: folder, file: file, text: text, invalidText: invalid, reference: LSPPosition(line: index, character: column))
    }
}

private final class SmokeDiagnostics: @unchecked Sendable {
    private let lock = NSLock()
    private var value = [LSPDiagnostic]()
    var items: [LSPDiagnostic] { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ items: [LSPDiagnostic]) { lock.lock(); value = items; lock.unlock() }
}

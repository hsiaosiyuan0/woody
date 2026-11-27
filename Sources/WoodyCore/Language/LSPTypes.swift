import Foundation

public struct LSPPosition: Codable, Hashable, Sendable {
    public var line: Int
    public var character: Int
    public init(line: Int, character: Int) { self.line = line; self.character = character }
    public init?(_ json: Any?) {
        guard let value = json as? [String: Any], let line = value["line"] as? Int, let character = value["character"] as? Int else { return nil }
        self.init(line: line, character: character)
    }
    public var json: [String: Any] { ["line": line, "character": character] }
}

public struct LSPRange: Codable, Hashable, Sendable {
    public var start: LSPPosition
    public var end: LSPPosition
    public init(start: LSPPosition, end: LSPPosition) { self.start = start; self.end = end }
    public init?(_ json: Any?) {
        guard let value = json as? [String: Any], let start = LSPPosition(value["start"]), let end = LSPPosition(value["end"]) else { return nil }
        self.init(start: start, end: end)
    }
    public var json: [String: Any] { ["start": start.json, "end": end.json] }
}

public struct LSPContentChange: Sendable {
    public var range: LSPRange?
    public var text: String
    public init(range: LSPRange? = nil, text: String) { self.range = range; self.text = text }
    public var json: [String: Any] {
        var value: [String: Any] = ["text": text]
        if let range { value["range"] = range.json }
        return value
    }
}

public struct LSPTextEdit: Sendable {
    public var range: LSPRange
    public var newText: String
    public init(range: LSPRange, newText: String) { self.range = range; self.newText = newText }
    public init?(_ json: Any?) {
        guard let value = json as? [String: Any], let range = LSPRange(value["range"]), let text = value["newText"] as? String else { return nil }
        self.init(range: range, newText: text)
    }
    public var json: [String: Any] { ["range": range.json, "newText": newText] }
}

public struct LSPLocation: Sendable {
    public var uri: URL
    public var range: LSPRange
    public init(uri: URL, range: LSPRange) { self.uri = uri; self.range = range }
    public init?(_ json: Any?) {
        guard let value = json as? [String: Any], let rawURI = (value["uri"] ?? value["targetUri"]) as? String,
              let uri = URL(string: rawURI), let range = LSPRange(value["range"] ?? value["targetSelectionRange"] ?? value["targetRange"]) else { return nil }
        self.init(uri: uri, range: range)
    }
    public var json: [String: Any] { ["uri": uri.absoluteString, "range": range.json] }
}

public struct LSPDiagnostic: Identifiable, Sendable {
    public var range: LSPRange
    public var severity: Int
    public var message: String
    public var source: String?
    public var code: String?
    public var id: String { "\(range.start.line):\(range.start.character):\(source ?? ""):\(message)" }
    public init(range: LSPRange, severity: Int = 1, message: String, source: String? = nil, code: String? = nil) {
        self.range = range; self.severity = severity; self.message = message; self.source = source; self.code = code
    }
    public init?(_ json: Any?) {
        guard let value = json as? [String: Any], let range = LSPRange(value["range"]), let message = value["message"] as? String else { return nil }
        self.init(range: range, severity: value["severity"] as? Int ?? 1, message: message, source: value["source"] as? String,
                  code: (value["code"] as? String) ?? (value["code"] as? NSNumber)?.stringValue)
    }
    public var json: [String: Any] {
        var result: [String: Any] = ["range": range.json, "severity": severity, "message": message]
        if let source { result["source"] = source }
        if let code { result["code"] = code }
        return result
    }
}

public enum LanguageServerKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case clangd, sourcekit, python = "pylsp", go = "gopls", typescript = "typescript-native", custom
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .clangd: return "C / C++ · clangd"
        case .sourcekit: return "Swift · SourceKit-LSP"
        case .python: return "Python · Python LSP Server"
        case .go: return "Go · gopls"
        case .typescript: return "TypeScript · Native LSP"
        case .custom: return "Plugin language server"
        }
    }
    public static func forLanguage(_ languageID: String) -> Self? {
        switch languageID {
        case "c", "cpp", "objective-c", "objective-cpp": return .clangd
        case "swift": return .sourcekit
        case "python": return .python
        case "go": return .go
        case "typescript", "typescriptreact", "javascript", "javascriptreact": return .typescript
        default: return nil
        }
    }
}

public struct LSPDocumentSnapshot: Sendable {
    public var text: String
    public var version: Int
    public init(text: String, version: Int) { self.text = text; self.version = version }
}

public enum LanguageIdentifier {
    public static func forFile(_ url: URL) -> String {
        switch url.lastPathComponent.lowercased() {
        case "cmakelists.txt": return "cmake"
        case "cmakecache.txt": return "cmake-cache"
        default: break
        }
        switch url.pathExtension.lowercased() {
        case "cmake": return "cmake"
        case "c", "h": return "c"
        case "cc", "cpp", "cxx", "c++", "hpp", "hh", "hxx": return "cpp"
        case "m": return "objective-c"
        case "mm": return "objective-cpp"
        case "swift": return "swift"
        case "py", "pyw": return "python"
        case "go": return "go"
        case "ts", "mts", "cts": return "typescript"
        case "tsx": return "typescriptreact"
        case "js", "mjs", "cjs": return "javascript"
        case "jsx": return "javascriptreact"
        case "json", "jsonc": return "json"
        case "md", "markdown", "mdown", "mkd", "mkdn": return "markdown"
        case "html", "htm": return "html"
        case "css": return "css"
        default: return "plaintext"
        }
    }
}

public enum LanguageServiceError: LocalizedError {
    case unavailable(LanguageServerKind), documentNotOpen, noTextProvider, unsupported(String), incompatibleEncoding(String)
    public var errorDescription: String? {
        switch self {
        case .unavailable(let kind): return "\(kind.title) was not found. Open Language Tools to configure its path or install it."
        case .documentNotOpen: return "The document is not connected to a language server."
        case .noTextProvider: return "The server requires a full document snapshot; this editor has not provided one."
        case .unsupported(let feature): return "This language server does not provide \(feature)."
        case .incompatibleEncoding(let encoding): return "The language server selected unsupported position encoding \(encoding)."
        }
    }
}

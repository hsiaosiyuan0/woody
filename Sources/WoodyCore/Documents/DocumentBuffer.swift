import Foundation

public struct BufferChange {
    public var from: Int
    public var to: Int
    public var insert: String
    public init(from: Int, to: Int, insert: String) { self.from = from; self.to = to; self.insert = insert }
}

public final class DocumentBuffer: Identifiable {
    public let id: String
    public var url: URL?
    public private(set) var version: Int = 1
    public private(set) var savedVersion: Int = 1
    public var language: String
    public var lineEnding = "LF"
    public var encoding = "UTF-8"
    public var hasBOM = false
    public var isRangePreview = false
    public var selection = NSRange(location: 0, length: 0)
    private var storage: NSMutableString?
    public var isDirty: Bool { version != savedVersion }
    public var length: Int { storage?.length ?? 0 }
    public var title: String { url?.lastPathComponent ?? "Untitled" }
    public var isLarge: Bool { length > 2 * 1024 * 1024 || isRangePreview }
    public var text: String {
        if storage == nil, let url { try? load(url: url) }
        return storage.map { $0 as String } ?? ""
    }

    public init(url: URL? = nil, text: String = "", id: String = UUID().uuidString) {
        self.id = id; self.url = url; self.storage = NSMutableString(string: text)
        self.language = Self.language(for: url)
    }

    public static func open(_ url: URL, full: Bool = false) throws -> DocumentBuffer {
        let buffer = DocumentBuffer(url: url.resolvingSymlinksInPath())
        try buffer.load(url: url, full: full)
        return buffer
    }

    public static func reference(_ url: URL) -> DocumentBuffer {
        let buffer=DocumentBuffer(url:url.resolvingSymlinksInPath())
        buffer.storage=nil
        return buffer
    }
    public func ensureLoaded() throws { if storage==nil,let url { try load(url:url) } }

    private func load(url: URL, full: Bool = false) throws {
        let size = (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
        if size > 64 * 1024 * 1024 && full { throw BufferError.tooLarge }
        let data: Data
        if size > 20 * 1024 * 1024 && !full {
            let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
            data = try file.read(upToCount: 4 * 1024 * 1024) ?? Data()
            isRangePreview = true
        } else { data = try Data(contentsOf: url, options: .mappedIfSafe) }
        if data.prefix(8192).contains(0), !data.starts(with: [0xff, 0xfe]), !data.starts(with: [0xfe, 0xff]) { throw BufferError.binary }
        var value: String
        if data.starts(with: [0xff, 0xfe]), let decoded = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) { value = decoded; encoding = "UTF-16LE"; hasBOM = true }
        else if data.starts(with: [0xfe, 0xff]), let decoded = String(data: data.dropFirst(2), encoding: .utf16BigEndian) { value = decoded; encoding = "UTF-16BE"; hasBOM = true }
        else if let decoded = String(data: data, encoding: .utf8) { value = decoded; encoding = "UTF-8" }
        else if isRangePreview { value = String(decoding: data, as: UTF8.self) }
        else { throw BufferError.invalidEncoding }
        if value.hasPrefix("\u{feff}") { value.removeFirst(); hasBOM = true }
        lineEnding = value.contains("\r\n") ? "CRLF" : "LF"
        value = value.replacingOccurrences(of: "\r\n", with: "\n")
        storage = NSMutableString(string: value)
    }

    public func substring(_ range: NSRange? = nil) -> String {
        _ = text
        guard let storage else { return "" }
        if let range { return storage.substring(with: NSIntersectionRange(range, NSRange(location: 0, length: storage.length))) }
        return storage as String
    }

    public func apply(_ changes: [BufferChange], baseVersion: Int, newVersion: Int) throws {
        guard !isRangePreview else { throw BufferError.readOnly }
        guard baseVersion == version, newVersion == version + 1 else { throw BufferError.versionMismatch }
        _ = text
        guard let storage else { throw BufferError.invalidEncoding }
        var end = 0
        for change in changes.sorted(by: { $0.from < $1.from }) {
            guard change.from >= end, change.to >= change.from, change.to <= storage.length else { throw BufferError.invalidRange }
            end = change.to
        }
        for change in changes.sorted(by: { $0.from > $1.from }) { storage.replaceCharacters(in: NSRange(location: change.from, length: change.to - change.from), with: change.insert) }
        version = newVersion
    }

    public func markSaved(version: Int) { savedVersion = version }
    public func unloadIfClean() { if !isDirty { storage = nil } }

    public func save(to destination: URL? = nil) throws {
        guard !isRangePreview else { throw BufferError.readOnly }
        guard let destination = destination ?? url else { throw BufferError.missingURL }
        let value = lineEnding == "CRLF" ? text.replacingOccurrences(of: "\n", with: "\r\n") : text
        let stringEncoding: String.Encoding = encoding == "UTF-16LE" ? .utf16LittleEndian : encoding == "UTF-16BE" ? .utf16BigEndian : .utf8
        guard var data = value.data(using: stringEncoding) else { throw BufferError.invalidEncoding }
        if hasBOM { data.insert(contentsOf: encoding == "UTF-16LE" ? [0xff, 0xfe] : encoding == "UTF-16BE" ? [0xfe, 0xff] : [0xef, 0xbb, 0xbf], at: 0) }
        try data.write(to: destination, options: .atomic)
        url = destination; language = Self.language(for: destination); savedVersion = version
    }

    public static func language(for url: URL?) -> String {
        switch url?.lastPathComponent.lowercased() {
        case "cmakelists.txt": return "cmake"
        case "cmakecache.txt": return "cmake-cache"
        default: break
        }
        switch url?.pathExtension.lowercased() ?? "" {
        case "cmake": return "cmake"
        case "json", "jsonc": return "json"
        case "md", "markdown", "mdown", "mkd", "mkdn": return "markdown"
        case "c": return "c"
        case "cc", "cpp", "cxx", "h", "hpp", "hh", "mm", "m": return "cpp"
        case "swift": return "swift"
        case "py", "pyw": return "python"
        case "go": return "go"
        case "ts", "mts", "cts": return "typescript"
        case "tsx": return "typescriptreact"
        case "js", "mjs", "cjs": return "javascript"
        case "jsx": return "javascriptreact"
        default: return "plaintext"
        }
    }

    public enum BufferError: LocalizedError {
        case binary, invalidEncoding, tooLarge, readOnly, versionMismatch, invalidRange, missingURL
        public var errorDescription: String? {
            switch self {
            case .binary: return "This is a binary file. Open it with another application."
            case .invalidEncoding: return "The file is not valid UTF-8 or BOM-marked UTF-16. Its original bytes have not been changed."
            case .tooLarge: return "Files over 64 MiB are available in read-only range view."
            case .readOnly: return "This is a read-only range preview. Use Open Full File for files up to 64 MiB."
            case .versionMismatch: return "The document changed before this edit could be applied."
            case .invalidRange: return "The editor sent an invalid text range."
            case .missingURL: return "Choose a destination before saving."
            }
        }
    }
}

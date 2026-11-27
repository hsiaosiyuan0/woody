import AppKit
import Combine
import WoodyCore

@MainActor final class EditorStatus: ObservableObject {
    @Published var cursor = "Ln 1, Col 1"
    @Published var language = "Plain Text"
    @Published var services: [LanguageServerKind: String] = [:]
    @Published var selection = NSRange(location:0,length:0)
    @Published var detail = ""
}

struct ProblemItem: Identifiable {
    var id = UUID().uuidString
    var url: URL
    var line: Int
    var column: Int
    var severity: Int
    var message: String
    var source: String
}
@MainActor final class ProblemsStore: ObservableObject {
    @Published var items: [ProblemItem] = []
    func set(_ diagnostics: [LSPDiagnostic], url: URL) {
        items.removeAll { $0.url == url && $0.source != "Build" }
        items += diagnostics.prefix(1000).map { ProblemItem(url:url,line:$0.range.start.line+1,column:$0.range.start.character+1,severity:$0.severity,message:$0.message,source:$0.source ?? "LSP") }
        if items.count > 10000 { items = Array(items.suffix(10000)) }
    }
}

@MainActor final class OutputStore: ObservableObject {
    @Published var text = ""
    @Published var channel = "Build"
    @Published var channels: [String] = ["Build","Debug Console","Extensions","Editor"]
    var onBatch:((String,String)->Void)?
    var onClear:((String)->Void)?
    var snapshots:[String:String]{buffers}
    private var buffers: [String:String] = [:]
    private var pending: [String:String] = [:]
    private var flushTask: Task<Void,Never>?
    private let logs = SettingsStore.appSupport.appendingPathComponent("Logs")
    private let logQueue = DispatchQueue(label:"woody.output.logs",qos:.utility)
    init() { try? FileManager.default.createDirectory(at:logs,withIntermediateDirectories:true) }
    func append(_ channel: String, _ value: String) {
        if !channels.contains(channel) { channels.append(channel) }
        pending[channel,default:""] += value
        if pending[channel]!.utf8.count > 2*1024*1024 { pending[channel] = String(pending[channel]!.suffix(1024*1024)) }
        if flushTask == nil { flushTask = Task { try? await Task.sleep(nanoseconds:34_000_000); flush(); flushTask=nil } }
    }
    private func flush() {
        for (key,value) in pending {
            var buffer = (buffers[key] ?? "") + value
            if buffer.utf8.count > 2*1024*1024 { buffer = "[Earlier output removed from the display; see saved logs]\n" + String(buffer.suffix(1024*1024)) }
            buffers[key] = buffer
            onBatch?(key,value)
            let file = logs.appendingPathComponent(key.replacingOccurrences(of:"/",with:"-")+".log")
            let data = Data(value.utf8)
            logQueue.async {
                let size = ((try? file.resourceValues(forKeys:[.fileSizeKey]))?.fileSize ?? 0)
                if size > 20*1024*1024 { try? FileManager.default.removeItem(at:file) }
                if !FileManager.default.fileExists(atPath:file.path) { FileManager.default.createFile(atPath:file.path,contents:nil) }
                if let handle = try? FileHandle(forWritingTo:file) { _ = try? handle.seekToEnd(); try? handle.write(contentsOf:data); try? handle.close() }
            }
        }
        pending.removeAll()
        if buffers.values.reduce(0,{$0+$1.utf8.count}) > 8*1024*1024 {
            for key in buffers.keys where key != channel { buffers[key] = String(buffers[key,default:""].suffix(256*1024)) }
        }
        text = buffers[channel] ?? ""
    }
    func select(_ value: String) { channel=value; text=buffers[value] ?? "" }
    func clear(_ selected:String?=nil) {let target=selected ?? channel;buffers[target]="";pending.removeValue(forKey:target);if target==channel{text=""};onClear?(target)}
    func revealLogs() { NSWorkspace.shared.open(logs) }
}

struct FileItem: Identifiable, Hashable {
    var url: URL
    var directory: Bool
    var id: String { url.path }
    var name: String { url.lastPathComponent }
    static let excluded = Set([".git",".build","node_modules",".venv","__pycache__","DerivedData",".DS_Store"])
    static func children(_ url: URL) -> [FileItem] {
        ((try? FileManager.default.contentsOfDirectory(at:url,includingPropertiesForKeys:[.isDirectoryKey],options:[])) ?? []).filter { !excluded.contains($0.lastPathComponent) }.map { FileItem(url:$0,directory:(try? $0.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) ?? false) }.sorted { a,b in a.directory != b.directory ? a.directory : a.name.localizedStandardCompare(b.name) == .orderedAscending }
    }
    static func files(_ root: URL, limit: Int = 50000) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at:root,includingPropertiesForKeys:[.isDirectoryKey],options:[]) else { return [] }
        var result: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            if excluded.contains(url.lastPathComponent) { enumerator.skipDescendants(); continue }
            if (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) != true { result.append(url) }
            if result.count >= limit { break }
        }
        return result
    }
}

struct SearchHit: Identifiable {
    let id = UUID()
    var url: URL
    var line: Int
    var text: String
}

struct AppCommand: Identifiable {
    var id: String
    var title: String
    var category: String
    var shortcut: String = ""
}

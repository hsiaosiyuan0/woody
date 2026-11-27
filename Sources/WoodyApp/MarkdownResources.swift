import AppKit
import WebKit

extension WorkspaceModel {
    /// Resolve resources against the workspace containing the document, or its folder if opened on its own.
    func markdownFile(documentID: String, path: String) -> URL? {
        guard path.hasPrefix("/"), let document = documents.first(where: { $0.id == documentID }),
              document.language == "markdown", let source = document.url?.standardizedFileURL.resolvingSymlinksInPath() else { return nil }
        let project = workspace?.standardizedFileURL.resolvingSymlinksInPath()
        let directory = project.flatMap { source.pathComponents.starts(with: $0.pathComponents) ? $0 : nil }
            ?? source.deletingLastPathComponent()
        let file = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        return file.pathComponents.starts(with: directory.pathComponents) ? file : nil
    }

    func openMarkdownLink(documentID: String, url: URL) throws -> Bool {
        if ["http", "https", "mailto"].contains(url.scheme?.lowercased()) { return NSWorkspace.shared.open(url) }
        guard url.isFileURL, (url.host ?? "").isEmpty, var file = markdownFile(documentID: documentID, path: url.path) else {
            throw NSError(domain: "Woody.Markdown", code: 1, userInfo: [NSLocalizedDescriptionKey: "This link is outside the document’s project folder."])
        }
        let values = try file.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
        if values.isDirectory == true {
            let readme = file.appendingPathComponent("README.md")
            guard let target = markdownFile(documentID: documentID, path: readme.path),
                  (try? target.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: file.path)
                return true
            }
            file = target
        } else if values.isRegularFile != true {
            return false
        }
        if MarkdownImages.mimeType(for: file) != nil { return NSWorkspace.shared.open(file) }
        openFile(file)
        if let fragment = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedFragment,
           let doc = activeDocument, doc.url?.path == file.path, doc.language == "markdown" {
            editor.send("markdownAnchor", payload: ["id": doc.id, "hash": "#" + fragment])
        }
        return true
    }
}

@MainActor final class MarkdownImages: NSObject, WKURLSchemeHandler {
    static let scheme = "woody-markdown"
    weak var model: WorkspaceModel?
    private var pending: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(model: WorkspaceModel) { self.model = model }

    static func mimeType(for file: URL) -> String? {
        switch file.pathExtension.lowercased() {
        case "png", "apng": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "svg": return "image/svg+xml"
        case "webp": return "image/webp"
        case "avif": return "image/avif"
        case "ico": return "image/x-icon"
        default: return nil
        }
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, url.host == "image",
              let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "document" })?.value,
              let file = model?.markdownFile(documentID: id, path: url.path),
              let mime = Self.mimeType(for: file) else {
            urlSchemeTask.didFailWithError(URLError(.noPermissionsToReadFile))
            return
        }
        let key = ObjectIdentifier(urlSchemeTask)
        pending[key] = Task {
            defer { pending[key] = nil }
            do {
                let data = try await Task.detached(priority: .utility) {
                    guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                        throw URLError(.fileIsDirectory)
                    }
                    return try Data(contentsOf: file, options: .mappedIfSafe)
                }.value
                guard !Task.isCancelled else { return }
                urlSchemeTask.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil))
                urlSchemeTask.didReceive(data)
                urlSchemeTask.didFinish()
            } catch {
                if !Task.isCancelled { urlSchemeTask.didFailWithError(error) }
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        pending.removeValue(forKey: ObjectIdentifier(urlSchemeTask))?.cancel()
    }
}

import AppKit
import SwiftUI
import WebKit

@MainActor final class EditorController: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    weak var model: WorkspaceModel?
    private(set) var webView: WKWebView!
    private(set) var isReady = false
    private var pending: [[String:Any]] = []
    private var writeTail: Task<Void,Never>?

    init(model: WorkspaceModel) {
        self.model = model
        super.init()
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(MarkdownImages(model: model), forURLScheme: MarkdownImages.scheme)
        configuration.userContentController.add(self, name: "woody")
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.underPageBackgroundColor = NSColor(red:40/255,green:44/255,blue:52/255,alpha:1)
        webView.isInspectable = ProcessInfo.processInfo.arguments.contains("--inspect")
        let file = Bundle.woodyResources.url(forResource: "Editor", withExtension: nil)!.appendingPathComponent("index.html")
        webView.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
    }

    var hasFocus: Bool { guard model?.webFocusContext=="editor",let view = webView.window?.firstResponder as? NSView else { return false }; return view === webView || view.isDescendant(of: webView) }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String:Any], let kind = body["kind"] as? String else { return }
        let payload = body["payload"] as? [String:Any] ?? [:]
        if kind == "ready" {
            isReady = true
            let queued = pending; pending.removeAll()
            for item in queued { send(item["kind"] as? String ?? "", payload: item["payload"] as? [String:Any] ?? [:]) }
            model?.editorDidBecomeReady()
        } else if kind == "changes" { model?.applyEditorChanges(payload) }
        else { Task { await model?.handleEditorMessage(kind, payload: payload) } }
    }
    func send(_ kind: String, payload: [String:Any] = [:]) {
        guard isReady else { pending.append(["kind":kind,"payload":payload]); return }
        let preceding=writeTail
        writeTail=Task { [weak self] in
            await preceding?.value
            guard let self else{return}
            do { _=try await webView.callAsyncJavaScript("return await window.woody.receive(message)", arguments:["message":["kind":kind,"payload":payload]],in:nil,contentWorld:.page) }
            catch { model?.report(error) }
        }
    }
    func call(_ kind: String, payload: [String:Any] = [:]) async throws -> Any? {
        guard isReady else { throw NSError(domain:"Woody",code:1,userInfo:[NSLocalizedDescriptionKey:"Editor is still loading"] ) }
        await writeTail?.value
        return try await webView.callAsyncJavaScript("return await window.woody.receive(message)", arguments:["message":["kind":kind,"payload":payload]], in:nil,contentWorld:.page)
    }
    func flush() async throws {
        guard isReady else { return }
        await writeTail?.value
        _ = try await webView.callAsyncJavaScript("return await window.woody.flush()",arguments:[:],in:nil,contentWorld:.page)
    }
    func snapshotDocument(_ id: String? = nil) async throws -> [String:Any]? {
        try await webView.callAsyncJavaScript("return window.woody.snapshot(id)",arguments:["id":id as Any? ?? NSNull()],in:nil,contentWorld:.page) as? [String:Any]
    }
    func saveSnapshot(to url: URL) async throws {
        let image = try await webView.takeSnapshot(configuration:nil)
        guard let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data:data), let png = bitmap.representation(using:.png,properties:[:]) else { return }
        try png.write(to:url)
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Reading links are handled by the host. Only the bundled workbench can own the native bridge.
        let entry = Bundle.woodyResources.url(forResource: "Editor", withExtension: nil)?.appendingPathComponent("index.html")
        let url = action.request.url
        decisionHandler(action.targetFrame?.isMainFrame == true && url?.isFileURL == true && url?.standardizedFileURL.path == entry?.standardizedFileURL.path ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { model?.report(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { model?.report(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isReady = false
        model?.appendOutput("Editor", "WebKit restarted. Restoring the native document mirror.\n")
        webView.reload()
    }
    func shutdown() { webView.configuration.userContentController.removeScriptMessageHandler(forName:"woody"); webView.stopLoading(); webView.navigationDelegate=nil }
}

struct EditorSurface: NSViewRepresentable {
    let controller: EditorController
    func makeNSView(context: Context) -> WKWebView { controller.webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

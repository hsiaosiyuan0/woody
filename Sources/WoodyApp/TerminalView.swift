import AppKit
import SwiftUI
import SwiftTerm

/// Holds one native terminal surface per workspace. Output never becomes SwiftUI text state.
@MainActor final class TerminalStore {
    private(set) var view: SwiftTerm.TerminalView?
    private var pending = [UInt8]()
    private var flushScheduled = false
    private var truncated = false
    private var visible = false
    private var appearanceKey = ""
    private let maximumPendingBytes = 512 * 1024

    func feed(_ text: String) {
        pending.append(contentsOf: text.utf8)
        if pending.count > maximumPendingBytes {
            pending.removeFirst(pending.count - maximumPendingBytes)
            truncated = true
        }
        guard view != nil, !flushScheduled else { return }
        flushScheduled = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 34_000_000)
            self?.flush()
        }
    }

    func mount(model: WorkspaceModel, delegate: TaskTerminalView.Coordinator) -> SwiftTerm.TerminalView {
        if view == nil {
            let options = TerminalOptions(cols: 100, rows: 28, convertEol: true, scrollback: 1000, enableSixelReported: false, kittyImageCacheLimitBytes: 4 * 1024 * 1024)
            view = SwiftTerm.TerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 240), font: .monospacedSystemFont(ofSize: 13, weight: .regular), options: options)
            view?.setAccessibilityLabel("Task terminal")
        }
        let terminal = view!
        terminal.terminalDelegate = delegate
        visible = true
        configure(model: model)
        flush()
        terminal.feed(text: "")
        terminal.needsDisplay = true
        return terminal
    }

    func configure(model: WorkspaceModel) {
        guard let view else { return }
        let requestedFamily = model.settings.values["editor.fontFamily"] as? String ?? "Menlo"
        let fontSize = (model.settings.values["terminal.fontSize"] as? NSNumber)?.doubleValue ?? (model.settings.values["editor.fontSize"] as? NSNumber)?.doubleValue ?? 13
        let ui = model.theme.raw["ui"] as? [String: String] ?? [:]
        let key = [model.theme.id, requestedFamily, String(fontSize), ui["window.background"] ?? "", ui["text.primary"] ?? "", ui["accent"] ?? ""].joined(separator: "|")
        guard key != appearanceKey else { return }
        appearanceKey = key
        let names = requestedFamily.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "'\"")) }
        let font = names.compactMap { NSFont(name: $0, size: CGFloat(fontSize)) }.first ?? NSFont.monospacedSystemFont(ofSize: CGFloat(fontSize), weight: .regular)
        if view.font.fontName != font.fontName || view.font.pointSize != font.pointSize { view.font = font }
        view.nativeBackgroundColor = NSColor(model.theme.background)
        view.nativeForegroundColor = NSColor(model.theme.foreground)
        view.caretColor = NSColor(model.theme.accent)
        view.appearance = NSAppearance(named: model.theme.isDark ? .darkAqua : .aqua)
    }

    func unmount() { visible = false }
    func clear() {
        pending.removeAll(keepingCapacity: true); truncated = false
        view?.getTerminal().resetToInitialState()
        view?.clearScrollback()
        view?.needsDisplay = true
    }
    private func flush() {
        flushScheduled = false
        guard let view, !pending.isEmpty else { return }
        if truncated {
            let note = Array("\r\n[Older terminal output was discarded before this view opened.]\r\n".utf8)
            if visible { view.feed(byteArray: note[...]) } else { view.getTerminal().feed(buffer: note[...]) }
            truncated = false
        }
        let chunk = pending
        pending.removeAll(keepingCapacity: true)
        if visible { view.feed(byteArray: chunk[...]) }
        else {
            // Continue terminal protocol responses, but avoid scheduling an off-screen redraw.
            view.getTerminal().feed(buffer: chunk[...])
        }
    }
}

@MainActor struct TaskTerminalView: NSViewRepresentable {
    @ObservedObject var model: WorkspaceModel
    func makeCoordinator() -> Coordinator { Coordinator(model: model, store: model.terminal) }
    func makeNSView(context: Context) -> SwiftTerm.TerminalView { model.terminal.mount(model: model, delegate: context.coordinator) }
    func updateNSView(_ view: SwiftTerm.TerminalView, context: Context) {
        context.coordinator.model = model
        model.terminal.configure(model: model)
    }
    static func dismantleNSView(_ view: SwiftTerm.TerminalView, coordinator: Coordinator) { coordinator.store?.unmount() }

    @MainActor final class Coordinator: NSObject, @preconcurrency TerminalViewDelegate {
        weak var model: WorkspaceModel?
        weak var store: TerminalStore?
        init(model: WorkspaceModel, store: TerminalStore) { self.model = model; self.store = store }
        func send(source: SwiftTerm.TerminalView, data: ArraySlice<UInt8>) { model?.sendTerminalInput(data) }
        func sizeChanged(source: SwiftTerm.TerminalView, newCols: Int, newRows: Int) { model?.resizeTerminal(columns: newCols, rows: newRows) }
        func setTerminalTitle(source: SwiftTerm.TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: SwiftTerm.TerminalView, directory: String?) {}
        func scrolled(source: SwiftTerm.TerminalView, position: Double) {}
        func rangeChanged(source: SwiftTerm.TerminalView, startY: Int, endY: Int) {}
        func bell(source: SwiftTerm.TerminalView) { NSSound.beep() }
        func clipboardCopy(source: SwiftTerm.TerminalView, content: Data) {
            guard let string = String(data: content, encoding: .utf8) else { return }
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(string, forType: .string)
        }
        func clipboardRead(source: SwiftTerm.TerminalView) -> Data? { nil }
        func iTermContent(source: SwiftTerm.TerminalView, content: ArraySlice<UInt8>) {}
        func requestOpenLink(source: SwiftTerm.TerminalView, link: String, params: [String: String]) { if let url = URL(string: link) { NSWorkspace.shared.open(url) } }
    }
}

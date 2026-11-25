import SwiftUI
import AppKit
import WoodyCore

struct ExtensionsPane: View {
    @ObservedObject var model: WorkspaceModel
    @State private var search = ""
    @State private var installing = false

    private var filtered: [InstalledPlugin] {
        model.plugins.plugins.filter { search.isEmpty || "\($0.name) \($0.id) \($0.runtime)".localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("EXTENSIONS").font(.system(size: 11, weight: .semibold)).foregroundStyle(model.theme.secondary)
                Spacer()
                Button(action: install) { Image(systemName: "plus") }.buttonStyle(.plain).help("Install Extension Folder")
                    .accessibilityLabel("Install Extension Folder").disabled(installing)
                Button { NSWorkspace.shared.open(model.plugins.userDirectory) } label: { Image(systemName: "folder") }
                    .buttonStyle(.plain).help("Open Extensions Folder").accessibilityLabel("Open Extensions Folder")
            }.padding(12)
            TextField("Search extensions", text: $search).textFieldStyle(.roundedBorder).padding(.horizontal, 10).padding(.bottom, 10)
            Divider().overlay(model.theme.border)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(filtered) { plugin in extensionCard(plugin) }
                    if filtered.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(search.isEmpty ? "Add your tools" : "No matching extensions").font(.headline)
                            Text(search.isEmpty ? "Install an extension folder to add commands, themes and language tools." : "Try a different name or runtime.")
                                .font(.system(size: 12)).foregroundStyle(model.theme.secondary)
                            if search.isEmpty { Button("Install Extension…", action: install) }
                        }.padding(10)
                    }
                }.padding(10)
            }
            Divider().overlay(model.theme.border)
            HStack(spacing: 6) {
                Image(systemName: "memorychip")
                Text("\(model.plugins.activeInstanceCount) active · \(model.plugins.activeProcessIDs.count) processes")
                Spacer(minLength: 0)
                Button { revealOutput() } label: { Image(systemName: "text.alignleft") }
                    .buttonStyle(.plain).help("Extension Output").accessibilityLabel("Show Extension Output")
            }.font(.system(size: 11)).foregroundStyle(model.theme.secondary).padding(10)
        }
        .foregroundStyle(model.theme.foreground)
        .background(model.theme.background)
    }

    private func extensionCard(_ plugin: InstalledPlugin) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: plugin.runtime == "declarative" ? "paintpalette" : "puzzlepiece.extension")
                    .font(.system(size: 20)).foregroundStyle(model.theme.accent).frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(plugin.name).font(.system(size: 12, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Text("\(runtimeTitle(plugin.runtime)) · \(plugin.version)").font(.system(size: 11)).foregroundStyle(model.theme.secondary)
                }
                Spacer(minLength: 0)
                Toggle("Enable \(plugin.name)", isOn: Binding(get: { plugin.enabled }, set: { enabled in
                    Task { await model.plugins.setEnabled(enabled, id: plugin.id) }
                })).toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            if let description = plugin.manifest["description"] as? String {
                Text(description).font(.system(size: 11)).foregroundStyle(model.theme.secondary).lineLimit(3)
            }
            HStack(spacing: 5) {
                Image(systemName: plugin.state == "failed" ? "exclamationmark.circle" : plugin.state == "active" ? "checkmark.circle" : "circle")
                Text(stateTitle(plugin.state))
                Spacer(minLength: 0)
                let commands = model.plugins.commands.filter { $0.pluginID == plugin.id }
                if !commands.isEmpty {
                    Menu {
                        ForEach(commands) { command in Button(command.title) { model.execute(command.id) } }
                    } label: { Text("Run") }
                    .menuStyle(.borderlessButton).fixedSize().disabled(!plugin.enabled)
                }
            }.font(.system(size: 11)).foregroundStyle(plugin.state == "failed" ? model.theme.color("status.error", fallback: "E06C75") : model.theme.secondary)
            if let error = plugin.lastError {
                Text(error).font(.system(size: 11)).foregroundStyle(model.theme.color("status.error", fallback: "E06C75"))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10).background(model.theme.elevated.opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
        .contextMenu {
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([plugin.directory]) }
            Button("Show Extension Output") { revealOutput() }
            if plugin.state == "active" { Button("Deactivate") { Task { await model.plugins.deactivate(id: plugin.id) } } }
            if plugin.state == "failed" { Button("Retry") { Task { do { try await model.plugins.activate(id: plugin.id, workspace: model.root) } catch { model.report(error) } } } }
            if plugin.directory.deletingLastPathComponent().standardizedFileURL == model.plugins.userDirectory.standardizedFileURL {
                Divider()
                Button("Uninstall", role: .destructive) { Task { do { try await model.plugins.uninstall(id: plugin.id) } catch { model.report(error) } } }
            }
        }
    }

    private func install() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.prompt = "Install Extension"; panel.message = "Choose the extension folder."
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        installing = true
        Task { defer { installing = false }; do { _ = try await model.plugins.install(directory: directory) } catch { model.report(error) } }
    }
    private func revealOutput() { model.panelVisible = true; model.panelTab = "Extensions"; model.output.select("Extensions") }
    private func runtimeTitle(_ runtime: String) -> String { runtime == "quickjs" ? "QuickJS" : runtime == "go" ? "Go" : "Theme & Configuration" }
    private func stateTitle(_ state: String) -> String {
        ["inactive": "Ready on demand", "active": "Active", "activating": "Starting…", "deactivating": "Stopping…", "failed": "Failed", "disabled": "Disabled", "declarative": "Loaded · no process"][state] ?? state.capitalized
    }
}

import SwiftUI
import AppKit
import UniformTypeIdentifiers
import WoodyCore

struct SettingsPanel: View {
    @ObservedObject var model: WorkspaceModel
    @State private var selectedTab = "editor"
    @State private var bindingScope = "user"
    @State private var bindingDrafts: [String: String] = [:]
    @State private var bindingMessage: String?
    @State private var bindingFailed = false
    @State private var installingDebugger: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Settings", systemImage: "gearshape").font(.system(size: 17, weight: .semibold))
                Spacer()
                Button("Done") { model.settingsVisible = false }.keyboardShortcut(.cancelAction)
            }.padding(18)
            Divider().overlay(model.theme.border)
            TabView(selection: $selectedTab) {
                editorSettings.tabItem { Label("Editor", systemImage: "textformat") }.tag("editor")
                appearanceSettings.tabItem { Label("Appearance", systemImage: "paintpalette") }.tag("appearance")
                keybindingsSettings.tabItem { Label("Keybindings", systemImage: "keyboard") }.tag("keybindings")
                toolSettings.tabItem { Label("Tools", systemImage: "wrench.and.screwdriver") }.tag("tools")
            }.padding(12)
            Divider().overlay(model.theme.border)
            HStack {
                if let error = model.settings.error {
                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(model.theme.color("status.error", fallback: "E06C75")).font(.system(size: 12)).lineLimit(2)
                } else { Text(selectedTab == "keybindings" ? "Apply saves your shortcuts. Invalid JSON keeps the current bindings." : "Settings save as you finish editing.").font(.system(size: 12)).foregroundStyle(model.theme.secondary) }
                Spacer()
                Button("Open Settings JSON") { openSettingsJSON() }
            }.padding(14)
        }
        .frame(minWidth: 780, idealWidth: 860, minHeight: 640, idealHeight: 700)
        .foregroundStyle(model.theme.foreground).background(model.theme.background)
        .tint(model.theme.accent).preferredColorScheme(model.theme.isDark ? .dark : .light)
        .onAppear { loadBindingDrafts() }
    }

    private var editorSettings: some View {
        Form {
            Section("Text") {
                TextField("Font family", text: stringBinding("editor.fontFamily", fallback: "SFMono-Regular, Menlo, monospace"))
                Stepper(value: numberBinding("editor.fontSize", fallback: 14), in: 8...48, step: 1) {
                    HStack { Text("Font size"); Spacer(); Text("\(Int(number("editor.fontSize", 14))) pt").monospacedDigit() }
                }
                Stepper(value: numberBinding("editor.lineHeight", fallback: 22), in: 10...96, step: 1) {
                    HStack { Text("Line height"); Spacer(); Text("\(Int(number("editor.lineHeight", 22))) pt").monospacedDigit() }
                }
                Toggle("Wrap long lines", isOn: boolBinding("editor.lineWrapping"))
            }
            Section("Indentation") {
                Stepper(value: numberBinding("editor.tabSize", fallback: 4), in: 1...16, step: 1) {
                    HStack { Text("Tab width"); Spacer(); Text("\(Int(number("editor.tabSize", 4))) spaces").monospacedDigit() }
                }
                Toggle("Indent with tabs", isOn: boolBinding("editor.indentWithTabs"))
            }
            Section("Files") {
                Picker("Auto-save", selection: stringBinding("files.autoSave", fallback: "off")) {
                    Text("Off").tag("off")
                    Text("After one second").tag("afterDelay")
                }
                Text("Auto-save applies to files that already have a location.").font(.system(size: 12)).foregroundStyle(model.theme.secondary)
            }
        }.formStyle(.grouped).scrollContentBackground(.hidden)
    }

    private var appearanceSettings: some View {
        Form {
            Section("Theme") {
                Picker("Color theme", selection: stringBinding("appearance.theme", fallback: "woody.theme.one-dark-pro")) {
                    ForEach(model.settings.themes) { theme in Text(theme.name).tag(theme.id) }
                }
                HStack {
                    Button("Import Theme…", action: importTheme)
                    Button("Create from Current…", action: createTheme)
                    Spacer()
                    Button("Edit Theme JSON", action: editCurrentTheme)
                }
            }
            Section("Preview") {
                VStack(alignment: .leading, spacing: 14) {
                    Text(model.settings.theme.name).font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 0) {
                        Text("let ").foregroundStyle(syntaxColor("keyword", "C678DD"))
                        Text("message").foregroundStyle(syntaxColor("variable", "E06C75"))
                        Text(" = ").foregroundStyle(model.theme.foreground)
                        Text("\"Hello, Woody\"").foregroundStyle(syntaxColor("string", "98C379"))
                    }.font(.system(size: 15, design: .monospaced))
                    HStack(spacing: 8) {
                        ForEach(["keyword", "function", "string", "number", "type", "comment"], id: \.self) { token in
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 4).fill(syntaxColor(token, "ABB2BF")).frame(width: 36, height: 18)
                                Text(token).font(.system(size: 10)).foregroundStyle(model.theme.secondary)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(18).background(model.theme.editorBackground, in: RoundedRectangle(cornerRadius: 8))
            }
        }.formStyle(.grouped).scrollContentBackground(.hidden)
    }

    private var keybindingsSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Save to", selection: $bindingScope) {
                    Text("User").tag("user")
                    if model.workspace != nil { Text("Workspace").tag("workspace") }
                }.pickerStyle(.segmented).frame(width: 230)
                Spacer()
                Button("Open in Editor") { saveBindings(openInEditor: true) }
                Button("Apply Keybindings") { saveBindings() }.keyboardShortcut("s", modifiers: .command)
            }
            Text("User shortcuts take precedence. Set disabled to true to remove a lower-priority binding.")
                .font(.system(size: 12)).foregroundStyle(model.theme.secondary)
            TextEditor(text: Binding(get: { bindingDrafts[bindingScope] ?? defaultBindingsJSON }, set: { bindingDrafts[bindingScope] = $0; bindingMessage = nil }))
                .font(.system(size: 12, design: .monospaced)).scrollContentBackground(.hidden)
                .padding(6).frame(minHeight: 180).background(model.theme.editorBackground, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(model.theme.border))
                .accessibilityLabel("Keybindings JSON")
            if let message = bindingMessage {
                Label(message, systemImage: bindingFailed ? "exclamationmark.circle" : "checkmark.circle")
                    .font(.system(size: 12)).foregroundStyle(bindingFailed ? model.theme.color("status.error", fallback: "E06C75") : model.theme.color("status.success", fallback: "98C379"))
            }
            bindingsSummary
        }.padding(16)
    }

    private var bindingsSummary: some View {
        let records = bindingRecords
        let shared = Set(Dictionary(grouping: records, by: { $0.key.lowercased() }).filter { $0.value.count > 1 }.keys)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Binding Sources & Shared Shortcuts").font(.system(size: 12, weight: .semibold))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(records.enumerated()), id: \.offset) { _, record in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(record.key).font(.system(size: 11, design: .monospaced)).frame(width: 135, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.command).font(.system(size: 11)).textSelection(.enabled)
                                if !record.condition.isEmpty { Text(record.condition).font(.system(size: 10, design: .monospaced)).foregroundStyle(model.theme.secondary) }
                            }
                            Spacer(minLength: 0)
                            Text(record.source).font(.system(size: 10)).foregroundStyle(model.theme.secondary)
                            if shared.contains(record.key.lowercased()) {
                                Image(systemName: "arrow.triangle.branch").foregroundStyle(model.theme.color("status.warning", fallback: "E5C07B"))
                                    .help("This shortcut has multiple bindings. Conditions and source precedence determine which runs.")
                            }
                            if record.disabled { Text("disabled").font(.system(size: 10)).foregroundStyle(model.theme.secondary) }
                        }
                    }
                }
            }.frame(height: 140)
        }
    }

    private var toolSettings: some View {
        Form {
            Section("Language Services") {
                ForEach(LanguageServerKind.allCases.filter { $0 != .custom }) { kind in
                    SettingsPathRow(settings: model.settings, key: "languageServers.\(kind.rawValue).path", title: kind.title, placeholder: "Automatic", directory: false)
                }
                HStack {
                    Button("Check Language Tools") { Task { await model.refreshTools() } }
                    Spacer()
                    Button("Show Tool Status") { model.settingsVisible = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { model.languageToolsVisible = true } }
                }
            }
            Section("Python & ESP-IDF") {
                SettingsPathRow(settings: model.settings, key: "python.interpreter", title: "Python interpreter", placeholder: "Project environment or python3", directory: false)
                SettingsPathRow(settings: model.settings, key: "idf.path", title: "ESP-IDF directory", placeholder: "Choose your ESP-IDF installation", directory: true)
                SettingsPathRow(settings: model.settings, key: "idf.board", title: "OpenOCD board profile", placeholder: "board/esp32s3-builtin.cfg", directory: false, browse: false)
            }
            Section("Debuggers") {
                HStack {
                    Button("Install Python Debugger") { installDebugger("python") }.disabled(installingDebugger != nil || model.installingTool != nil)
                    Button("Install Go Debugger") { installDebugger("go") }.disabled(installingDebugger != nil || model.installingTool != nil)
                    if installingDebugger != nil { ProgressView().controlSize(.small); Text("Installing…").font(.system(size: 12)) }
                    Spacer()
                }
                Text("LLDB comes with the selected Xcode or Swift toolchain.").font(.system(size: 12)).foregroundStyle(model.theme.secondary)
            }
            Section("Build & Debug Executables") {
                ForEach(["cmake", "ninja", "swift", "go", "python", "tsc", "clang", "clang++", "lldb-dap", "dlv", "openocd", "gdb"], id: \.self) { name in
                    SettingsPathRow(settings: model.settings, key: "tools.\(name)", title: name, placeholder: "Automatic", directory: false)
                }
            }
        }.formStyle(.grouped).scrollContentBackground(.hidden)
    }

    private func number(_ key: String, _ fallback: Double) -> Double { (model.settings.values[key] as? NSNumber)?.doubleValue ?? fallback }
    private func installDebugger(_ kind: String) {
        guard installingDebugger == nil, model.installingTool == nil else { return }
        installingDebugger=kind
        model.installingTool="debug-\(kind)"
        Task {
            defer { installingDebugger=nil; if model.installingTool == "debug-\(kind)" { model.installingTool=nil } }
            do {
                let executable=try await DebugToolInstaller.install(kind,onLog:{ text in Task { @MainActor in model.appendOutput("Language Services",text) } })
                model.appendOutput("Language Services","Debugger installed at \(executable.path)\n")
                if kind == "go" { model.settings.set("tools.dlv",value:executable.path) }
            } catch { model.report(error) }
        }
    }
    private func numberBinding(_ key: String, fallback: Double) -> Binding<Double> { Binding(get: { number(key, fallback) }, set: { model.settings.set(key, value: Int($0)) }) }
    private func stringBinding(_ key: String, fallback: String) -> Binding<String> { Binding(get: { model.settings.values[key] as? String ?? fallback }, set: { model.settings.set(key, value: $0) }) }
    private func boolBinding(_ key: String) -> Binding<Bool> { Binding(get: { model.settings.values[key] as? Bool ?? false }, set: { model.settings.set(key, value: $0) }) }
    private func syntaxColor(_ token: String, _ fallback: String) -> Color { Color(hex: (model.theme.raw["syntax"] as? [String: String])?[token] ?? fallback) }
    private var defaultBindingsJSON: String { "{\n  \"version\": \"1\",\n  \"bindings\": [\n  ]\n}" }
    private func bindingURL(_ scope: String) -> URL? { scope == "user" ? model.settings.userDirectory.appendingPathComponent("keybindings.json") : model.workspace?.appendingPathComponent(".woody/keybindings.json") }

    private func loadBindingDrafts() {
        for scope in ["user", "workspace"] where bindingDrafts[scope] == nil {
            if let path = bindingURL(scope), let data = try? Data(contentsOf: path), let text = String(data: data, encoding: .utf8) { bindingDrafts[scope] = text }
            else { bindingDrafts[scope] = defaultBindingsJSON }
        }
    }

    private func saveBindings(openInEditor: Bool = false) {
        do {
            guard let url = bindingURL(bindingScope), let data = (bindingDrafts[bindingScope] ?? defaultBindingsJSON).data(using: .utf8),
                  let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], object["version"] as? String == "1",
                  let bindings = object["bindings"] as? [[String: Any]] else { throw settingsError("Use version \"1\" and a bindings array.") }
            for binding in bindings {
                guard let key = binding["key"] as? String, !key.isEmpty, let command = binding["command"] as? String, !command.isEmpty else { throw settingsError("Each binding needs a key and command.") }
                if let when = binding["when"], !(when is String) { throw settingsError("A binding's when condition must be text.") }
            }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            model.settings.reload(); bindingFailed = false; bindingMessage = "Keybindings saved."
            if openInEditor { model.openFile(url); model.settingsVisible = false }
        } catch { bindingFailed = true; bindingMessage = error.localizedDescription }
    }

    private struct BindingRecord { var key: String; var command: String; var condition: String; var source: String; var disabled: Bool }
    private var bindingRecords: [BindingRecord] {
        let all = model.settings.bindings()
        let user = storedBindings("user")
        let project = storedBindings("workspace")
        let extensionCount = model.settings.pluginBindings.count
        let defaultCount = max(0, all.count - user.count - project.count - extensionCount)
        return all.enumerated().map { index, item in
            let source = index < defaultCount ? "Default" : index < defaultCount + extensionCount ? "Extension" : index < defaultCount + extensionCount + project.count ? "Workspace" : "User"
            return BindingRecord(key: item["key"] as? String ?? "", command: item["command"] as? String ?? "", condition: item["when"] as? String ?? "", source: source, disabled: item["disabled"] as? Bool ?? false)
        }
    }
    private func storedBindings(_ scope: String) -> [[String: Any]] {
        guard let url = bindingURL(scope), let object = try? model.settings.readObject(url) else { return [] }
        return object["bindings"] as? [[String: Any]] ?? []
    }

    private func importTheme() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]; panel.prompt = "Import Theme"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try model.settings.importTheme(url) } catch { model.report(error) }
    }
    private func createTheme() {
        let panel = NSSavePanel(); panel.allowedContentTypes = [.json]; panel.nameFieldStringValue = "my-theme.json"; panel.directoryURL = model.settings.userDirectory.appendingPathComponent("themes")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var raw = model.theme.raw; raw["id"] = "user.theme.custom-" + UUID().uuidString.prefix(8).lowercased(); raw["name"] = url.deletingPathExtension().lastPathComponent
            try JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys]).write(to: url, options: .atomic)
            try model.settings.importTheme(url)
            model.openFile(model.settings.userDirectory.appendingPathComponent("themes").appendingPathComponent(url.lastPathComponent)); model.settingsVisible = false
        } catch { model.report(error) }
    }
    private func editCurrentTheme() {
        let directory = model.settings.userDirectory.appendingPathComponent("themes")
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        if let file = urls.first(where: { ((try? model.settings.readObject($0))?["id"] as? String) == model.theme.id }) {
            model.openFile(file); model.settingsVisible = false
        } else { createTheme() }
    }
    private func openSettingsJSON() {
        let url = model.settings.userDirectory.appendingPathComponent("settings.json")
        do { if !FileManager.default.fileExists(atPath: url.path) { try Data("{}\n".utf8).write(to: url) }; model.openFile(url); model.settingsVisible = false }
        catch { model.report(error) }
    }
    private func settingsError(_ message: String) -> Error { NSError(domain: "Woody.Settings", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
}

private struct SettingsPathRow: View {
    @ObservedObject var settings: SettingsStore
    let key: String
    let title: String
    let placeholder: String
    let directory: Bool
    var browse = true
    @State private var draft = ""
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 180, alignment: .leading)
            TextField(placeholder, text: $draft).textFieldStyle(.roundedBorder).font(.system(size: 11, design: .monospaced)).focused($focused).onSubmit(save)
                .onChange(of: focused) { _, hasFocus in if !hasFocus { save() } }
            if browse { Button("Choose…", action: choose).controlSize(.small) }
            if !draft.isEmpty { Button { draft = ""; save() } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).help("Use Automatic Selection").accessibilityLabel("Use Automatic Selection for \(title)") }
        }
        .onAppear { draft = settings.values[key] as? String ?? "" }
        .onDisappear(perform: save)
        .onChange(of: settings.values[key] as? String ?? "") { _, value in if !focused { draft = value } }
    }
    private func save() { let value = draft.trimmingCharacters(in: .whitespacesAndNewlines); if value != (settings.values[key] as? String ?? "") { settings.set(key, value: value) } }
    private func choose() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = directory; panel.canChooseFiles = !directory; panel.prompt = "Choose"; panel.message = title
        if !draft.isEmpty { panel.directoryURL = URL(fileURLWithPath: draft).deletingLastPathComponent() }
        if panel.runModal() == .OK, let url = panel.url { draft = url.path; save() }
    }
}

struct LanguageToolsPanel: View {
    @ObservedObject var model: WorkspaceModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("Language Tools", systemImage: "curlybraces").font(.system(size: 17, weight: .semibold))
                Spacer()
                Button { Task { await model.refreshTools() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }.disabled(model.installingTool != nil)
                if model.installingTool?.hasPrefix("debug-") == true { ProgressView().controlSize(.small); Text("Installing debugger…").font(.system(size:12)) }
                Button("Done") { model.languageToolsVisible = false }.keyboardShortcut(.cancelAction)
            }.padding(18)
            Divider().overlay(model.theme.border)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(model.tools) { tool in toolRow(tool) }
                    if model.tools.isEmpty { ProgressView("Finding language tools…").padding(20) }
                }.padding(18)
            }
            Divider().overlay(model.theme.border)
            HStack {
                Button("Tool Paths…") { model.languageToolsVisible = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { model.settingsVisible = true } }
                Spacer()
                Button("Show Output") { model.panelVisible = true; model.panelTab = "Language Services"; model.output.select("Language Services"); model.languageToolsVisible = false }
            }.padding(14)
        }.frame(width: 710, height: 580).foregroundStyle(model.theme.foreground).background(model.theme.background)
            .tint(model.theme.accent).preferredColorScheme(model.theme.isDark ? .dark : .light)
            .task { await model.refreshTools() }
    }
    private func toolRow(_ tool: LanguageToolStatus) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(tool.kind.title, systemImage: tool.available ? "checkmark.circle.fill" : "circle.dashed").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tool.available ? model.theme.foreground : model.theme.secondary)
                Spacer()
                if model.installingTool == tool.kind.rawValue { ProgressView().controlSize(.small); Text("Installing…").font(.system(size: 12)) }
                else if [.python, .go, .typescript].contains(tool.kind) {
                    Button(tool.available ? "Reinstall" : "Install") { model.installTool(tool.kind) }.disabled(model.installingTool != nil)
                } else if !tool.available {
                    Button("Choose Executable…") { choose(tool.kind) }
                }
            }
            if let executable = tool.executable {
                Text(executable.path).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).foregroundStyle(model.theme.secondary)
            }
            Text(tool.detail).font(.system(size: 12)).foregroundStyle(model.theme.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(model.theme.elevated.opacity(0.65), in: RoundedRectangle(cornerRadius: 7))
    }
    private func choose(_ kind: LanguageServerKind) {
        let panel = NSOpenPanel(); panel.prompt = "Use Executable"; panel.message = kind.title
        if panel.runModal() == .OK, let url = panel.url { model.settings.set("languageServers.\(kind.rawValue).path", value: url.path); Task { await model.refreshTools() } }
    }
}

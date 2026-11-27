import AppKit
import SwiftUI

struct WoodyTheme: Identifiable {
    var id: String
    var name: String
    var raw: [String: Any]
    var background: Color { color("window.background", fallback: "21252B") }
    var editorBackground: Color { Color(hex: (raw["editor"] as? [String:String])?["background"] ?? "#282C34") }
    var foreground: Color { color("text.primary", fallback: "ABB2BF") }
    var secondary: Color { color("text.secondary", fallback: "9DA5B4") }
    var accent: Color { color("accent", fallback: "61AFEF") }
    var border: Color { color("border.subtle", fallback: "363C46") }
    var elevated: Color { color("surface.elevated", fallback: "2C313C") }
    var isDark: Bool { (raw["appearance"] as? String) != "light" }
    func color(_ key: String, fallback: String) -> Color { Color(hex: (raw["ui"] as? [String:String])?[key] ?? fallback) }
}

extension Color {
    init(hex: String) {
        let value = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var number: UInt64 = 0; Scanner(string: value).scanHexInt64(&number)
        if value.count == 8 { self.init(.sRGB, red: Double((number >> 24) & 255)/255, green: Double((number >> 16) & 255)/255, blue: Double((number >> 8) & 255)/255, opacity: Double(number & 255)/255) }
        else { self.init(.sRGB, red: Double((number >> 16) & 255)/255, green: Double((number >> 8) & 255)/255, blue: Double(number & 255)/255, opacity: 1) }
    }
}

@MainActor final class SettingsStore: ObservableObject {
    static let appSupport = ProcessInfo.processInfo.environment["WOODY_DATA_DIR"].map{URL(fileURLWithPath:$0)} ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Woody")
    let userDirectory = appSupport.appendingPathComponent("User")
    @Published var values: [String:Any] = [:]
    @Published var themes: [WoodyTheme] = []
    @Published var theme: WoodyTheme
    @Published var error: String?
    var workspace: URL?
    var pluginBindings: [[String:Any]] = []
    var onChange: (() -> Void)?
    private var user: [String:Any] = [:]
    private var projectValues: [String:Any] = [:]
    private var pluginDefaults: [String:Any] = [:]

    init() {
        let path = Bundle.woodyResources.url(forResource: "Themes", withExtension: nil)!.appendingPathComponent("one-dark-pro.json")
        let raw = (try? JSONSerialization.jsonObject(with: Data(contentsOf: path))) as? [String:Any] ?? [:]
        theme = WoodyTheme(id: "woody.theme.one-dark-pro", name: "One Dark Pro", raw: raw)
        themes = [theme]
        try? FileManager.default.createDirectory(at: userDirectory.appendingPathComponent("themes"), withIntermediateDirectories: true)
        reload()
    }

    func reload(workspace: URL? = nil) {
        if let workspace { self.workspace = workspace }
        do {
            let settingsURL = userDirectory.appendingPathComponent("settings.json")
            user = try readObject(settingsURL)
            projectValues=[:]
            if let workspace = self.workspace {
                let project = try readObject(workspace.appendingPathComponent(".woody/workspace.json"))
                projectValues=project["settings"] as? [String:Any] ?? [:]
            }
            let merged=mergedValues()
            for (key,range) in [("editor.fontSize",8.0...48.0),("editor.lineHeight",10.0...96.0),("editor.tabSize",1.0...16.0)] {
                guard let number=merged[key] as? NSNumber,range.contains(number.doubleValue) else {throw NSError(domain:"Woody.Settings",code:1,userInfo:[NSLocalizedDescriptionKey:"\(key) must be a number from \(Int(range.lowerBound)) to \(Int(range.upperBound))."]) }
            }
            values = merged
            var collected = Array(themes.prefix(1))
            for url in (try? FileManager.default.contentsOfDirectory(at: userDirectory.appendingPathComponent("themes"), includingPropertiesForKeys: nil)) ?? [] where url.pathExtension == "json" {
                let raw = try readObject(url)
                try validateTheme(raw)
                collected.append(WoodyTheme(id: raw["id"] as? String ?? url.lastPathComponent, name: raw["name"] as? String ?? url.deletingPathExtension().lastPathComponent, raw: raw))
            }
            themes = collected
            if let selected = themes.first(where: { $0.id == values["appearance.theme"] as? String }) { theme = selected }
            error = nil; onChange?()
        } catch { self.error = error.localizedDescription }
    }

    private func mergedValues()->[String:Any]{
        var merged:[String:Any]=["appearance.theme":"woody.theme.one-dark-pro","editor.fontSize":14,"editor.lineHeight":22,"editor.fontFamily":"SFMono-Regular, Menlo, monospace","editor.tabSize":4,"editor.indentWithTabs":false,"editor.lineWrapping":false,"files.autoSave":"off"]
        for layer in [pluginDefaults,user,projectValues]{merged.merge(layer){_,new in new}}
        return merged
    }
    func applyPluginDefaults(_ defaults:[String:Any]){
        guard !NSDictionary(dictionary:pluginDefaults).isEqual(to:defaults) else{return}
        pluginDefaults=defaults
        let merged=mergedValues()
        if !NSDictionary(dictionary:values).isEqual(to:merged){values=merged}
    }

    func readObject(_ url: URL) throws -> [String:Any] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        guard let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String:Any] else { throw NSError(domain: "Woody", code: 1, userInfo: [NSLocalizedDescriptionKey:"Expected a JSON object in \(url.lastPathComponent)"]) }
        return object
    }
    func set(_ key: String, value: Any) {
        user[key] = value
        do { try JSONSerialization.data(withJSONObject: user, options: [.prettyPrinted,.sortedKeys]).write(to: userDirectory.appendingPathComponent("settings.json"), options: .atomic); reload() }
        catch { self.error = error.localizedDescription }
    }
    func validateTheme(_ raw: [String:Any]) throws {
        guard let editor = raw["editor"] as? [String:Any], editor["background"] is String, editor["foreground"] is String, raw["syntax"] is [String:Any] else { throw NSError(domain:"Woody",code:1,userInfo:[NSLocalizedDescriptionKey:"A theme needs editor.background, editor.foreground and syntax tokens."]) }
    }
    func importTheme(_ url: URL) throws {
        let raw = try readObject(url); try validateTheme(raw)
        let destination = userDirectory.appendingPathComponent("themes").appendingPathComponent(url.lastPathComponent)
        if destination != url { try Data(contentsOf:url).write(to:destination,options:.atomic) }
        reload(); set("appearance.theme", value:raw["id"] as? String ?? url.lastPathComponent)
    }
    func editorConfiguration() -> [String:Any] { ["terminalFontSize":values["terminal.fontSize"] ?? 14,"theme":theme.raw,"fontSize":values["editor.fontSize"] ?? 14,"lineHeight":values["editor.lineHeight"] ?? 22,"fontFamily":values["editor.fontFamily"] ?? "Menlo, monospace","wrap":values["editor.lineWrapping"] ?? false,"tabSize":values["editor.tabSize"] ?? 4,"indentWithTabs":values["editor.indentWithTabs"] ?? false] }
    func bindings() -> [[String:Any]] {
        let defaults: [[String:Any]] = [
            ["key":"ctrl+g","command":"woody.editor.gotoLine","when":"editorFocus"],
            ["key":"cmd+shift+v","command":"woody.editor.markdownPreview","when":"editorLangId == 'markdown' && !terminalFocus && !inputFocus"],
            ["key":"cmd+o","command":"woody.file.open"], ["key":"cmd+shift+o","command":"woody.workspace.open"], ["key":"cmd+n","command":"woody.file.new"], ["key":"cmd+s","command":"woody.file.save"], ["key":"cmd+shift+s","command":"woody.file.saveAs"], ["key":"cmd+w","command":"woody.file.close"], ["key":"cmd+p","command":"woody.files.quickOpen"], ["key":"cmd+shift+p","command":"woody.commands.showPalette"], ["key":"cmd+b","command":"woody.build"], ["key":"cmd+j","command":"woody.panel.toggle"], ["key":"cmd+\\","command":"woody.editor.split"], ["key":"cmd+,","command":"woody.settings"], ["key":"cmd+shift+f","command":"woody.search"], ["key":"f5","command":"woody.debug.start","when":"!terminalFocus && !inputFocus"], ["key":"shift+f5","command":"woody.debug.stop","when":"!terminalFocus && !inputFocus"], ["key":"f10","command":"woody.debug.next","when":"!terminalFocus && !inputFocus"], ["key":"f11","command":"woody.debug.stepIn","when":"!terminalFocus && !inputFocus"], ["key":"shift+f11","command":"woody.debug.stepOut","when":"!terminalFocus && !inputFocus"]
        ]
        var result = defaults + pluginBindings
        for path in [workspace?.appendingPathComponent(".woody/keybindings.json"), userDirectory.appendingPathComponent("keybindings.json")].compactMap({$0}) {
            if let object = try? readObject(path), let bindings = object["bindings"] as? [[String:Any]] { result += bindings }
        }
        return result
    }
}

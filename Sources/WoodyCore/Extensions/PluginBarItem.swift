import Foundation
import CoreFoundation

/// One manifest contribution, scoped to its extension and bar.
public struct PluginBarItem {
    public struct Key: Hashable {
        public let pluginID: String
        public let location: String
        public let id: String
    }
    public let key: Key
    public let command: String
    public let when: String?
    public let alignment: String
    public let order: Double
    public var title: String
    public var tooltip: String
    public var icon: String
    public var visible: Bool
    public var enabled: Bool

    init?(_ item: [String: Any], pluginID: String, commandTitle: String?) {
        guard let location = item["location"] as? String, ["toolbar", "statusBar"].contains(location) else { return nil }
        command = item["command"] as? String ?? ""
        let id = item["id"] as? String ?? command
        guard !id.isEmpty else { return nil }
        title = item["title"] as? String ?? commandTitle ?? ""
        guard !title.isEmpty || !command.isEmpty else { return nil }
        key = Key(pluginID: pluginID, location: location, id: id)
        alignment = item["alignment"] as? String ?? (location == "toolbar" ? "right" : "left")
        guard alignment == "left" || alignment == "right" else { return nil }
        order = item["order"] as? Double ?? 0
        when = item["when"] as? String
        tooltip = item["tooltip"] as? String ?? ""
        icon = item["icon"] as? String ?? ""
        visible = item["visible"] as? Bool ?? true
        enabled = item["enabled"] as? Bool ?? true
    }

    mutating func apply(_ patch: [String: Any]) throws {
        for (key, value) in patch {
            switch (key, value) {
            case ("title", let text as String) where !text.isEmpty: title = text
            case ("tooltip", let text as String): tooltip = text
            case ("icon", let name as String): icon = name
            case ("visible", let flag as NSNumber) where CFGetTypeID(flag) == CFBooleanGetTypeID(): visible = flag.boolValue
            case ("enabled", let flag as NSNumber) where CFGetTypeID(flag) == CFBooleanGetTypeID(): enabled = flag.boolValue
            default: throw PluginError.invalidManifest("Invalid workbench item property \(key)")
            }
        }
    }
}

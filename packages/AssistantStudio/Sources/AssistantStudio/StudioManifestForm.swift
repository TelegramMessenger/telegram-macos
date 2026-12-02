import Foundation
import LoomPlugins

public struct StudioManifestForm {
    public private(set) var object: [String: Any]

    public init(json: String) throws {
        guard let object = StudioJSON.object(Data(json.utf8)) else { throw StudioError("plugin.json is not a JSON object") }
        self.object = object
    }

    public var name: String {
        get { object["name"] as? String ?? "" }
        set { object["name"] = newValue }
    }

    public var version: String {
        get { object["version"] as? String ?? "" }
        set { object["version"] = newValue }
    }

    public var permissions: [(id: String, required: Bool, reason: String)] {
        (object["permissions"] as? [[String: Any]] ?? []).compactMap { item in
            (item["id"] as? String).map { ($0, item["required"] as? Bool ?? false, item["reason"] as? String ?? "") }
        }
    }

    public var entries: [[String: Any]] {
        object["extensions"] as? [[String: Any]] ?? []
    }

    public static var catalog: [(id: String, summary: String)] {
        StudioCapabilities.permissionRows.filter { $0.0 != "network:<host>" }.map { ($0.0, $0.1) }
    }

    public static var points: [String] {
        LoomPluginPoint.allCases.map(\.rawValue)
    }

    public mutating func toggle(permission id: String) {
        var list = object["permissions"] as? [[String: Any]] ?? []
        if let index = list.firstIndex(where: { $0["id"] as? String == id }) {
            list.remove(at: index)
        } else {
            list.append(["id": id, "required": false, "reason": ""])
        }
        object["permissions"] = list
    }

    public mutating func addNetworkHost(_ raw: String) -> String? {
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !host.isEmpty else { return nil }
        let id = "network:" + host
        if !permissions.contains(where: { $0.id == id }) { toggle(permission: id) }
        return id
    }

    public mutating func setAuthor(_ author: String) {
        object["author"] = author
    }

    public mutating func toggleRequired(_ id: String) {
        updatePermission(id) { $0["required"] = !($0["required"] as? Bool ?? false) }
    }

    public mutating func setReason(_ reason: String, for id: String) {
        updatePermission(id) { $0["reason"] = String(reason.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400)) }
    }

    private mutating func updatePermission(_ id: String, _ update: (inout [String: Any]) -> Void) {
        var list = object["permissions"] as? [[String: Any]] ?? []
        guard let index = list.firstIndex(where: { $0["id"] as? String == id }) else { return }
        update(&list[index])
        object["permissions"] = list
    }

    public mutating func addEntry(point raw: String, title: String) {
        guard let point = LoomPluginPoint(rawValue: raw) else { return }
        var list = entries
        let taken = Set(list.compactMap { $0["id"] as? String })
        let base = DraftStore.slug(raw).replacingOccurrences(of: "-", with: "")
        var id = String(base.prefix(40))
        var counter = 2
        while taken.contains(id) {
            id = String(base.prefix(40)) + "\(counter)"
            counter += 1
        }
        let documents = object["documents"] as? [String: String] ?? [:]
        let document = documents["main"] != nil ? "main" : (documents.keys.sorted().first ?? "main")
        let fallback = name.isEmpty ? raw : name
        let limit = point == .chatListBadge ? 24 : 80
        var entry: [String: Any] = ["id": id, "point": raw, "document": document, "title": String((title.isEmpty ? fallback : title).prefix(limit))]
        switch point {
        case .link, .command: entry["trigger"] = id
        case .timer: entry["interval"] = 3600
        case .widget: entry["size"] = "medium"
        case .overlay: entry["target"] = "window"
        default: break
        }
        list.append(entry)
        object["extensions"] = list
        if let required = point.requiredEventPermission ?? (point == .overlay ? point.surfacePermission : nil), !permissions.contains(where: { $0.id == required }) {
            toggle(permission: required)
            toggleRequired(required)
        }
    }

    public mutating func removeEntry(_ id: String) {
        object["extensions"] = entries.filter { $0["id"] as? String != id }
    }

    public var json: String {
        String(decoding: StudioJSON.data(object), as: UTF8.self)
    }

    public var problems: [String] {
        var out: [String] = []
        for permission in permissions where permission.reason.trimmingCharacters(in: .whitespaces).isEmpty {
            out.append("Give \(permission.id) a reason; the consent sheet shows it to the user")
        }
        var stamped = object
        if stamped["author"] == nil { stamped["author"] = StudioTemplates.author }
        if stamped["format"] == nil { stamped["format"] = 1 }
        if stamped["minimumEngineVersion"] == nil { stamped["minimumEngineVersion"] = "1.0.0" }
        do {
            guard StudioJSON.data(stamped).count <= 64 << 10 else { throw StudioError("plugin.json exceeds 64 KiB") }
            let manifest = try LoomPluginMetadata.decode(LoomPluginManifest.self, from: StudioJSON.value(stamped))
            try manifest.validate()
        } catch let error as DecodingError {
            out.append("plugin.json: " + AssistantStudio.describe(error))
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            out.append(message)
            let hint = AssistantStudio.hint(message)
            if hint != "Fix the reported problem and run addon_check again." { out.append(hint) }
        }
        return out
    }
}

import Foundation
import LoomPlugins

extension StudioManifestForm {
    public init(json: String) throws {
        self.init(object: try LoomPluginMetadata.developerObject(Data(json.utf8)))
    }

    public static var catalog: [(id: String, summary: String)] {
        StudioCapabilities.permissionRows.filter { $0.0 != "network:<host>" }.map { ($0.0, $0.1) }
    }

    public static var points: [String] {
        LoomPluginPoint.allCases.map(\.rawValue)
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

import Foundation

public struct StudioManifestForm {
    public package(set) var object: [String: Any]

    package init(object: [String: Any]) { self.object = object }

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

    public mutating func removeEntry(_ id: String) {
        object["extensions"] = entries.filter { $0["id"] as? String != id }
    }

    public var json: String {
        String(decoding: StudioJSON.data(object), as: UTF8.self)
    }
}

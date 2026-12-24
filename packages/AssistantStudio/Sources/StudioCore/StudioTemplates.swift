import Foundation

struct StudioTemplate {
    let kind: String
    let summary: String
    let entries: [[String: Any]]
    let permissions: [(String, String)]
    let mock: [String: Any]?
    let modulePaths: [String]

    private var folder: String { "Starters/" + kind }

    var source: String { StudioResources.text(folder + "/main.loom") }
    var test: String { StudioResources.text(folder + "/main.test.loom") }
    var modules: [String: String] {
        Dictionary(uniqueKeysWithValues: modulePaths.map { path in
            (path, StudioResources.text(folder + "/" + path))
        })
    }

    func document(_ title: String) -> String {
        replacingTitle(in: source, with: title)
    }

    private func replacingTitle(in text: String, with title: String) -> String {
        text.replacingOccurrences(of: "{{TITLE}}", with: title.replacingOccurrences(of: "\"", with: "'"))
    }

    var guideSection: String {
        "## \(kind)\n\n\(summary)\n\n```loom\n\(document("Example").trimmingCharacters(in: .whitespacesAndNewlines))\n```"
    }

    func files(id: String, name: String, title: String) -> [String: String] {
        let manifest: [String: Any] = [
            "format": 1, "id": id, "name": name, "version": "1.0.0", "author": StudioTemplates.author,
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "permissions": permissions.map { ["id": $0.0, "required": !["notifications", "drafts.write"].contains($0.0), "reason": $0.1] },
            "extensions": entries.map { entry in
                entry.mapValues { value -> Any in
                    guard let text = value as? String else { return value }
                    return text.replacingOccurrences(of: "{{TITLE}}", with: String(title.prefix(entry["point"] as? String == "chatListBadge" ? 24 : 80)))
                }
            }
        ]
        var out: [String: String] = [
            "plugin.json": String(decoding: StudioJSON.data(manifest), as: UTF8.self),
            "documents/main.loom": document(title),
            "tests/main.test.loom": replacingTitle(in: test, with: title)
        ]
        if let mock { out["tests/main.mock.json"] = String(decoding: StudioJSON.data(mock), as: UTF8.self) }
        for (path, text) in modules { out[path] = replacingTitle(in: text, with: title) }
        return out
    }
}

enum StudioTemplates {
    static let author = "Dictator"

    private static let catalog = StudioResources.objects("starters.json").map { entry -> StudioTemplate in
        guard let kind = entry["kind"] as? String,
              let summary = entry["summary"] as? String,
              let entries = entry["entries"] as? [[String: Any]],
              let permissions = entry["permissions"] as? [[String: String]] else {
            preconditionFailure("Invalid Assistant Studio starter catalog")
        }
        return StudioTemplate(kind: kind, summary: summary, entries: entries, permissions: permissions.map { permission in
            guard let id = permission["id"], let reason = permission["reason"] else {
                preconditionFailure("Invalid Assistant Studio starter permission: \(kind)")
            }
            return (id, reason)
        }, mock: entry["mock"] as? [String: Any], modulePaths: entry["modules"] as? [String] ?? [])
    }

    static let kinds = catalog.filter { $0.kind != "empty" }

    static let empty = catalog.first { $0.kind == "empty" }!

    static func template(_ kind: String) -> StudioTemplate? {
        kinds.first { $0.kind == kind }
    }
}

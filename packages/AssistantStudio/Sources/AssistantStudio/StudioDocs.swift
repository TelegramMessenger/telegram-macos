import Foundation
import LoomCompiler
import LoomCore
import LoomPlugins
import LoomTelegram

enum StudioDocs {
    static let readLimit = 8000
    static let topicLimit = 11500
    static let addonPages = LoomDocs.referencePages + ["testing", "troubleshooting", "game", "physics", "scene3d", "audio"]
    static let topicSources = ["overview", "points", "permissions", "images", "views", "tests", "examples", "screens", "limits"]

    static let readLine = "addon_capabilities(id: \"<id>\") returns one section (at most 8 KB); add part: 2 for the rest of a longer one."

    static let index = LoomDocIndex(sections())

    static func sections() -> [LoomDocSection] {
        var out = StudioLookup.entries.map(\.section)
        let allowed = Set(StudioCapabilities.allowedViews)
        for section in LoomDocs.catalogSections() where section.kind != "view" || allowed.contains(section.names) {
            out.append(section)
        }
        out += LoomDocs.pageSections(addonPages)
        out += LoomDocs.markdownSections(StudioCapabilities.addonLanguageNotes, id: "addon/language", topic: "language", kind: "addon")
        for topic in topicSources {
            guard let text = StudioCapabilities.text(topic) else { continue }
            out += LoomDocs.markdownSections(text, id: "addon/\(topic)", topic: topic, kind: "addon")
        }
        if let design = LoomDesignGuide.text {
            out += LoomDocs.markdownSections(design, id: LoomDesignGuide.topic, topic: LoomDesignGuide.topic, kind: "design")
        }
        return out
    }

    static func read(_ id: String, part: Int) -> String? {
        index.read(id, part: part, limit: readLimit) { id, part in "addon_capabilities(id: \"\(id)\", part: \(part))" }
    }

    static func topic(_ topic: String, _ text: String, part: Int) -> [String: Any] {
        let paged = LoomDocIndex.contents(text, title: topic, part: part, limit: topicLimit) { part in
            "addon_capabilities(topic: \"\(topic)\", part: \(part)), or addon_capabilities(query: \"<english words>\") for one section"
        }
        return ["topic": topic, "text": paged, "topics": StudioCapabilities.topics]
    }

    static func size(_ value: Any) -> Int {
        guard JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value) else { return 0 }
        return data.count
    }
}

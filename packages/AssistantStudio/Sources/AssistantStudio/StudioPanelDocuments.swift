import Foundation
import LoomCore

enum StudioPanelDocuments {
    static let pluginPanel = "studio.plugin.panel"
    static let floatingBubble = "studio.bubble"
    static let stage = "studio.stage"

    private static let lock = NSLock()
    private static var cache: [String: Document] = [:]

    static func document(_ id: String) throws -> Document {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[id] { return cached }
        let bundle = Bundle.module
        let direct = bundle.resourceURL.flatMap { try? Data(contentsOf: $0.appendingPathComponent("Loom/\(id).loomb")) }
        guard let data = direct ?? bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom").flatMap({ try? Data(contentsOf: $0) }) else {
            throw StudioError("no Loom document \(id) in the AssistantStudio bundle", kind: "unavailable")
        }
        let document = try Document(data: data, limits: .bundled)
        cache[id] = document
        return document
    }
}

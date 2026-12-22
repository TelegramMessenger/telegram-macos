import Foundation
import LoomAppsCore

public enum LoomAppsDemo {
    public static let chatsGlanceID = "chats-glance"

    public static var chatsGlanceSource: String? {
        guard let url = Bundle.module.url(forResource: chatsGlanceID, withExtension: "loom", subdirectory: "Demo") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    public static func chatsGlanceManifest() throws -> LoomAppManifest {
        try LoomAppManifest(id: chatsGlanceID, title: "Chats Glance", permissions: ["chats.read"], width: 340, height: 460)
    }

    @discardableResult
    public static func installChatsGlance(in store: LoomAppStore) throws -> LoomAppManifest {
        guard let source = chatsGlanceSource else { throw LoomAppStoreError("missing_demo", "The demo source is missing from this build.") }
        let manifest = try chatsGlanceManifest()
        try store.save(manifest, source: source, icon: icon())
        return manifest
    }

    public static func icon(side: Int = 256) -> Data? {
        guard side > 0, let url = Bundle.module.url(forResource: "\(chatsGlanceID)-\(side)", withExtension: "png", subdirectory: "Demo") else { return nil }
        return try? Data(contentsOf: url)
    }
}

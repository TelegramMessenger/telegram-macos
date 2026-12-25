import Foundation
import LoomCore

public enum LoomTelegramModules {
    public static let names = ["amounts", "bubble", "colors", "dates", "entities", "giftcard", "markdown", "names", "peerStatus", "perks", "presence", "preview", "rights", "table", "timer", "typedName", "usernames"]

    public static func register() {
        for name in names {
            let urls = LoomTelegramResources.candidates(name, "loom", folder: "modules")
            if let text = urls.lazy.compactMap({ try? String(contentsOf: $0, encoding: .utf8) }).first {
                LoomHostModules.register("telegram:" + name, text: LoomTelegramResources.normalized(text))
            }
        }
    }
}

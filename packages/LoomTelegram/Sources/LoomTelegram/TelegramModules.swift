import Foundation
import LoomApp

public enum LoomTelegramModules {
    public static let names = ["amounts", "articleActions", "articleFlow", "avatar", "boosts", "bubble", "casing", "colors", "countdown", "counts", "dates", "entities", "giftcard", "giftrarity", "markdown", "names", "peerStatus", "people", "perks", "preview", "refusals", "removals", "rights", "searchfield", "sizes", "starbadge", "table", "timer", "typedName", "usernames"]

    public static func register() {
        for name in names {
            let urls = LoomTelegramResources.candidates(name, "loom", folder: "modules")
            if let text = urls.lazy.compactMap({ try? String(contentsOf: $0, encoding: .utf8) }).first {
                LoomHostModules.register("telegram:" + name, text: LoomTelegramResources.normalized(text))
            }
        }
    }
}

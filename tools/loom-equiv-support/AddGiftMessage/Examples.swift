import LoomCore
import LoomTelegram
@testable import AddGiftMessageFixture

func addGiftMessageExamples() -> [ScreenExample] {
    func example(_ name: String, sender: String?, shaped: Bool) -> ScreenExample {
        ScreenExample(name: name, identifiesUnnamedTapsByPath: true, makeLibrary: { _ in
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("starGiftAddMessage.draft") { _, _, update in
                if let sender { update(draft(sender, shaped: shaped)) }
                return {}
            }
            return libraries
        })
    }
    return [example("loading", sender: nil, shaped: false), example("caption", sender: "Alice >", shaped: true),
            example("plain-fallback", sender: "**Alice** 😃", shaped: false), example("empty-name", sender: "", shaped: false)]
}

import LoomCore
import LoomTelegram
@testable import NftGiftFixture

func nftGiftExamples() -> [ScreenExample] {
    func example(_ mode: String, preview: Bool, converted: Bool = false) -> ScreenExample {
        let gift = NftState.Gift(title: "Plush [Pepe]", number: 42)
        let state = NftState(source: mode == "previewWear" ? .previewWear(1, gift) : .other, isPreview: preview, converted: converted)
        return ScreenExample(name: mode, functions: ["giftCrafting.state": [:]], identifiesUnnamedTapsByPath: true, makeLibrary: { _ in
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("starGiftNft.state") { _, _, update in
                update(NftFixture(state: state).record(mode: mode, giftName: "\(gift.title) #\(gift.number)"))
                return {}
            }
            return libraries
        })
    }
    return [example("previewWear", preview: true), example("giftUpgrade", preview: false),
            example("preview", preview: true), example("quickLook", preview: true, converted: true)]
}

import AppKit
import LoomCore
import LoomTelegram
import LoomUI
import TelegramContext
import TelegramCore

public enum StarAuctionInfoLoomLibrary {
    public static func make(context: any AccountContextProtocol, gift: StarGift.Gift) -> (libraries: LoomLibraries, layers: LoomHostedLayerFactory) {
        let libraries = LoomLibraries([LoomTelegramLibraries.stars])
        libraries.implementSource("stars.auctionInfo") { _, _, update in
            update(.record([
                "roundSize": gift.auctionGiftsPerRound.map { .int(Int($0)) } ?? .null,
                "sticker": .string("stars:auctionGift"),
            ]))
            return {}
        }
        let layers: LoomHostedLayerFactory = { [weak context] element in
            guard element.style.image == "stars:auctionGift", let context else { return nil }
            return GiftStickerHost(account: context.account, file: gift.file, playPolicy: .loop)
        }
        return (libraries, layers)
    }
}

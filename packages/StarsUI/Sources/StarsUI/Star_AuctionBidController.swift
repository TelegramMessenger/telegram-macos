import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomAppKit

public final class GiftBidRequest: LoomScreenLibrary {
    public let auction: GiftAuctionContext
    public let gift: StarGift.Gift
    public let invoice: (Bool, Int64) -> BotPaymentInvoiceSource
    private let context: any AccountContextProtocol, session = StarPurchaseSession(), images: any LoomPeerAvatarSource

    public init?(context: any AccountContextProtocol, auction: GiftAuctionContext, peerId: PeerId, hideName: Bool = true, text: String = "", entities: [MessageTextEntity] = []) {
        guard let gift = auction.gift.generic else { return nil }
        (self.context, self.auction, self.gift) = (context, auction, gift)
        invoice = { update, amount in
            .starGiftAuctionBid(update: update, hideName: hideName, peerId: peerId, giftId: gift.id, bidAmount: amount, text: text, entities: entities)
        }
        let artwork = LoomImagePipeline(), account = context.account
        let star = starsBundleStickerFile("star_currency_new")
        for (name, file, once) in [("emoji:auctionBidStars", star, false), ("emoji:auctionBidBalance", star, true), ("emoji:auctionBidGift", gift.file, false)] {
            artwork.register(name) { _, size, _, update in
                let sticker = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: once ? .onceEnd : .loop, contentDidUpdate: { update($0, false) })
                sticker.isPlayable = true
                return { sticker.isPlayable = false }
            }
        }
        artwork.register("auctionBidInputStar") { _, _, _, update in
            update(TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed(), true); return nil
        }
        images = LoomPeerAvatars.make(account: account, fallback: artwork, placeholderFont: { _ in .avatar(13) })
    }

    public func bind(_ screen: inout LoomScreenConfiguration) { screen.images = images }

    public func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self, weak screen] value in
            guard case let .record(fields) = value, let self, let screen else { return }
            LoomScreens.open("stars.auctionbid", context: context, state: fields.dictionary, native: ["request": self], window: screen.loomView?.window as? Window) { [weak screen] result in
                if result == .bool(true) { _ = screen?.handle("customPlaced") }
            }
        }
    }

    public func purchase(_ payment: Signal<SendBotPaymentResult, SendBotPaymentFormError>) -> Signal<SendBotPaymentResult, SendBotPaymentFormError>? {
        starGiftPurchaseSignal(count: 1, session: session, closesSessionOnCompletion: false, make: { payment })
    }

    public func failure(_ error: SendBotPaymentFormError) -> Value {
        let failure = StarsPaymentFormFailure(error).auctionArguments
        return ["key": failure[0], "message": failure[1]]
    }
}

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

public final class GiftBidRequest {
    public let auction: GiftAuctionContext
    public let gift: StarGift.Gift
    public let invoice: (Bool, Int64) -> BotPaymentInvoiceSource
    private let session = StarPurchaseSession()

    init(_ auction: GiftAuctionContext, _ gift: StarGift.Gift, invoice: @escaping (Bool, Int64) -> BotPaymentInvoiceSource) {
        self.auction = auction
        self.gift = gift
        self.invoice = invoice
    }

    public func purchase(_ payment: Signal<SendBotPaymentResult, SendBotPaymentFormError>) -> Signal<SendBotPaymentResult, SendBotPaymentFormError>? {
        starGiftPurchaseSignal(count: 1, session: session, closesSessionOnCompletion: false, make: { payment })
    }

    public func failure(_ error: SendBotPaymentFormError) -> Value {
        let failure = StarsPaymentFormFailure(error).auctionArguments
        return ["key": failure[0], "message": failure[1]]
    }
}

public func Star_AuctionBidController(context: any AccountContextProtocol, peerId: EnginePeer.Id, gift: StarGift.Gift, auctionContext: GiftAuctionContext, hideName: Bool = true, text: String = "", entities: [MessageTextEntity] = []) -> LoomScreenModal? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let request = GiftBidRequest(auctionContext, gift) { update, amount in
        .starGiftAuctionBid(update: update, hideName: hideName, peerId: peerId, giftId: gift.id, bidAmount: amount, text: text, entities: entities)
    }
    let artwork = LoomImagePipeline()
    let account = context.account
    for (name, file, once) in [
        ("emoji:auctionBidStars", starsBundleStickerFile("star_currency_new"), false),
        ("emoji:auctionBidBalance", starsBundleStickerFile("star_currency_new"), true),
        ("emoji:auctionBidGift", gift.file, false),
    ] {
        artwork.register(name) { _, size, _, update in
            let sticker = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: once ? .onceEnd : .loop, contentDidUpdate: { update($0, false) })
            sticker.isPlayable = true
            return { sticker.isPlayable = false }
        }
    }
    artwork.register("auctionBidInputStar") { _, _, _, update in
        update(TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed(), true)
        return nil
    }
    let images = LoomPeerAvatars.make(account: account, fallback: artwork, placeholderFont: { _ in .avatar(13) })
    let source = LoomScreenSource.bundled(id: "stars.auctionbid", bundle: .module)
    guard let modal = LoomScreens.make(source, environment: environment, account: context, images: images) as? LoomScreenModal else { return nil }
    _ = modal.screen.hostObject("giftBid") { request }
    modal.screen.onPublish = { [weak screen = modal.screen] value in
        guard case let .record(fields) = value, let screen else { return }
        let meta: [String: Value] = ["width": 300, "analytics": "gifts.auction.custom_bid", "modalBackground": .null, "background": .null, "closeButton": true, "headerEdge": .null]
        let state = Dictionary(uniqueKeysWithValues: fields.map { ($0.0, $0.1) })
        guard let custom = LoomScreens.make(source, environment: environment, account: context, title: L.star.auctionBidPlaceCustomBid, state: state, images: images, meta: meta, onResult: { [weak screen] result in
            if result == .bool(true) { _ = screen?.handle("customPlaced") }
        }) as? LoomScreenModal else { return }
        _ = custom.screen.hostObject("giftBid") { request }
        LoomScreens.present(custom, for: screen.loomView?.window as? Window ?? context.window)
    }
    return modal
}

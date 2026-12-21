import AppAnalytics
import InlineStickerLayer
import InputDataUI
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import LoomAppKit

extension StarsLoomScreens {
    static func purchase(_ environment: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let context = args.context, let source: BotPaymentInvoiceSource = args.native("source") else { return nil }
        let invoice: TelegramMediaInvoice? = args.native("invoice")
        let type: StarPurchaseType
        if let image: TelegramMediaImage = args.native("image") {
            type = .paidMedia(image, .init(photoCount: args.state["photoCount"]?.asInt ?? 0, videoCount: args.state["videoCount"]?.asInt ?? 0))
        } else {
            type = args.native("type") ?? .bot
        }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: args.native("analyticsContext") ?? Analytics.shared.unresolvedContext())
        guard let order = StarInvoice(context: context, invoice: invoice, source: source, type: type, origin: origin, completion: args.native("completion") ?? { _ in }) else { return nil }
        return LoomScreenConfiguration(images: invoiceImages(context: context, type: type, invoice: invoice), onResult: order.deliver, configure: { content in
            guard let modal = content as? LoomScreenModal else { return }
            _ = modal.screen.hostObject("starInvoice") { order }
            modal.analyticsContext = order.origin
            modal.screen.analyticsContext = order.origin
            modal.screen.onClose = { [weak screen = modal.screen] in _ = screen?.handle("closed") }
            modal.screen.onPublish = { _ in order.close() }
        })
    }
}

private func invoiceImages(context: any AccountContextProtocol, type: StarPurchaseType, invoice: TelegramMediaInvoice?) -> any LoomPeerAvatarSource {
    let account = context.account
    let icons = LoomImagePipeline()
    icons.register("emoji:starsPurchaseBalance") { _, size, _, update in
        let file = starsBundleStickerFile("star_currency_new")
        var sticker: InlineStickerItemLayer? = InlineStickerItemLayer(account: account, inlinePacksContext: nil, emoji: .init(fileId: file.fileId.id, file: file, emoji: clown), size: size, playPolicy: .onceEnd, textColor: theme.colors.text, contentDidUpdate: { image in
            update(image, false)
        })
        sticker?.isPlayable = true
        return { sticker?.isPlayable = false; sticker = nil }
    }
    let media = LoomMediaImages(fallback: icons)
    if case let .paidMedia(image, _) = type {
        media.update(["starsPurchase": .init(media: image, dimensions: image.representationForDisplayAtSize(PixelDimensions(100, 100))?.dimensions.size, usesSharedCache: false, signal: { scale in
            chatMessagePhoto(account: account, imageReference: .standalone(media: image), scale: scale)
        })])
    } else if let photo = invoice?.photo, let invoice = invoice {
        media.update(["starsPurchase": .init(media: invoice, dimensions: photo.dimensions?.size, signal: { scale in
            starsWebPhoto(account: account, photo: photo, scale: scale)
        })])
    }
    return LoomPeerAvatars.make(account: account, fallback: media)
}

import InputDataUI
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramUtils

func invoiceImages(context: any AccountContextProtocol, type: StarPurchaseType, invoice: TelegramMediaInvoice?) -> any LoomPeerAvatarSource {
    let account = context.account
    let media = LoomMediaImages()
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

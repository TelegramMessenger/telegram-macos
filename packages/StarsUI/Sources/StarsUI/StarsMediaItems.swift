import Foundation
import LoomAppKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramMedia
import TelegramMediaImages

func starsTransactionMediaItem(account: Account, transaction: StarsContext.State.Transaction, side: CGFloat) -> LoomMediaImages.Item? {
    guard let media = transaction.media.first, let messageId = transaction.paidMessageId else { return nil }
    let reference = StarsTransactionReference(peerId: messageId.peerId, ton: transaction.count.currency == .ton, id: transaction.id, isRefund: transaction.flags.contains(.isRefund))
    let fallback = NSMakeSize(side, side)
    if let image = media as? TelegramMediaImage {
        let dimensions = image.representationForDisplayAtSize(PixelDimensions(fallback))?.dimensions.size ?? fallback
        return LoomMediaImages.Item(media: image, dimensions: dimensions) { scale in
            chatMessagePhoto(account: account, imageReference: .starsTransaction(transaction: reference, media: image), scale: scale, synchronousLoad: false, autoFetchFullSize: true)
        }
    }
    if let file = media as? TelegramMediaFile {
        return LoomMediaImages.Item(media: file, dimensions: file.dimensions?.size ?? fallback) { scale in
            chatMessageVideo(account: account, fileReference: .starsTransaction(transaction: reference, media: file), scale: scale)
        }
    }
    return nil
}

func starsWebPhotoItem(account: Account, photo: TelegramMediaWebFile, side: CGFloat, cacheId: Int64? = nil) -> LoomMediaImages.Item {
    let media: Media = cacheId.map { TelegramMediaImage(imageId: MediaId(namespace: 0, id: $0), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []) } ?? photo
    return LoomMediaImages.Item(media: media, dimensions: photo.dimensions?.size ?? NSMakeSize(side, side)) { scale in
        starsWebPhoto(account: account, photo: photo, scale: scale)
    }
}

public func starsWebPhoto(account: Account, photo: TelegramMediaWebFile, scale: CGFloat) -> Signal<ImageDataTransformation, NoError> {
    Signal { subscriber in
        let fetch = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: .standalone(resource: photo.resource)).start()
        let image = chatMessageWebFilePhoto(account: account, photo: photo, scale: scale).start(next: subscriber.putNext, completed: subscriber.putCompletion)
        return ActionDisposable {
            image.dispose()
            fetch.dispose()
        }
    }
}

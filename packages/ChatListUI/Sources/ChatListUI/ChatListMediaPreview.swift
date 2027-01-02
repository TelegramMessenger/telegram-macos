import Foundation
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramMedia

func chatListPreviewMedia(_ messages: [EngineRawMessage], context: any AccountContextProtocol, size: CGSize, limit: Int = .max) -> [(message: EngineRawMessage, media: EngineRawMedia, size: CGSize)] {
    var specs: [(message: EngineRawMessage, media: EngineRawMedia, size: CGSize)] = []
    var index: Int32 = 0

    func append(_ message: EngineRawMessage, media: EngineRawMedia, paid: Bool) {
        let message = paid ? message.withUpdatedId(.init(peerId: message.id.peerId, namespace: message.id.namespace, id: message.id.id &+ index)) : message
        index &+= 1
        guard specs.count < limit, !LockdownContentPolicy.restricts(message) else { return }
        if let image = media as? TelegramMediaImage, largestImageRepresentation(image.representations) != nil {
            specs.append((message, image, size))
        } else if let file = media as? TelegramMediaFile, file.isVideo, (!file.isInstantVideo || file.videoMessageLayout != nil), file.dimensions != nil, !file.probablySticker {
            specs.append((message, file, size))
        }
    }

    for message in messages where message.restrictedText(context.contentSettings) == nil {
        if specs.count >= limit { break }
        for media in message.media {
            if let paid = media as? TelegramMediaPaidContent {
                for extended in paid.extendedMedia {
                    switch extended {
                    case let .preview(dimensions, thumbnail, _):
                        guard let dimensions, let thumbnail else { continue }
                        append(message, media: TelegramMediaImage(dimension: dimensions, immediateThumbnailData: thumbnail), paid: true)
                    case let .full(media): append(message, media: media, paid: true)
                    }
                }
            } else if !message.containsSecretMedia && !context.coversMedia(of: message) {
                append(message, media: media, paid: false)
            }
        }
    }
    return specs
}

func chatListMediaPreviewItem(context: any AccountContextProtocol, message: EngineRawMessage, media: EngineRawMedia) -> LoomMediaImages.Item? {
    let account = context.account
    guard !LockdownContentPolicy.restricts(message) else { return nil }
    if context.coversMedia(of: message) { return concealedChatListMediaPreviewItem(account: account, message: message, media: media) }
    if let image = media as? TelegramMediaImage, let representation = largestImageRepresentation(image.representations) {
        let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
        return LoomMediaImages.Item(media: image, dimensions: representation.dimensions.size, signal: { scale in
            mediaGridMessagePhoto(account: account, imageReference: reference, scale: scale, drawsPlaceholder: false)
        })
    }
    if let file = media as? TelegramMediaFile, let dimensions = file.dimensions {
        let reference = FileMediaReference.message(message: MessageReference(message), media: file)
        return LoomMediaImages.Item(media: file, dimensions: dimensions.size, signal: { scale in
            chatMessageVideo(account: account, fileReference: reference, scale: scale, autoFetchFullSize: true)
        })
    }
    return nil
}

private func concealedChatListMediaPreviewItem(account: Account, message: EngineRawMessage, media: EngineRawMedia) -> LoomMediaImages.Item? {
    let image: TelegramMediaImage
    if let photo = media as? TelegramMediaImage {
        image = photo
    } else if let file = media as? TelegramMediaFile {
        image = TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations, immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
    } else { return nil }
    let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
    return LoomMediaImages.Item(media: image, dimensions: nil, usesSharedCache: false, signal: { scale in
        chatSecretPhoto(account: account, imageReference: reference, scale: scale)
    })
}

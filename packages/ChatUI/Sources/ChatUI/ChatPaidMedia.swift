import PlatformServices
import TelegramCore
import Postbox
import LoomUI; import Colors
import LocalAnimations
import TelegramUtils
import InlineStickerLayer
import Foundation; import InputTextView
import ChatModeTypes

enum ChatPaidMediaItem {
    struct Full {
        let media: Media
        let position: PlatformCorners
        let rect: NSRect
    }
    struct Preview {
        let arguments: TransformImageArguments
        let image: TelegramMediaImage
        let rect: NSRect
    }
    case full(Full)
    case preview(Preview)
}

func makePaidPreviewItem(media: TelegramExtendedMedia, rect: CGRect, position: PlatformCorners, bubble: LoomImageOptions?) -> ChatPaidMediaItem {
    let corners = LoomImageOptions.chatMedia(position, bubble: bubble)

    switch media {
    case let .preview(dimensions, immediateThumbnailData, _):
        let arguments = TransformImageArguments(corners: corners, imageSize: dimensions?.size ?? rect.size, boundingSize: rect.size)
        return .preview(ChatPaidMediaItem.Preview(arguments: arguments, image: .init(imageId: .init(namespace: 0, id: 0), representations: [], immediateThumbnailData: immediateThumbnailData, reference: nil, partialReference: nil, flags: []), rect: rect))
    case let .full(media):
        return .full(ChatPaidMediaItem.Full(media: media, position: position, rect: rect))
    }
    
}

enum ChatPaidMedia {
    struct Presentation {
        let label: TelegramTextLayout
        let unlock: Bool

        func overlay(in content: CGRect) -> ChatLoomVisualBubble.Paid.Overlay? {
            guard let plan = ChatCompactPaidPresentation.overlay(content, text: label.layoutSize, unlock: unlock) else { return nil }
            return (text: label, frame: plan.frame, textOrigin: plan.textOrigin, radius: plan.radius, unlock: unlock)
        }
    }

    static func presentation(_ message: Message, media: TelegramMediaPaidContent, preview: Bool) -> Presentation? {
        let admin = messageMainPeer(.init(message))?._asPeer().isAdmin == true
        guard let plan = ChatCompactPaidPresentation.label(amount: media.amount, preview: preview, admin: admin, symbol: clown) else { return nil }
        return Presentation(label: label(plan).paragraph.layout(width: .greatestFiniteMagnitude), unlock: plan.kind == "unlock")
    }

    static func label(_ plan: (kind: String, text: String)) -> ChatTextSpans {
        let white = PlatformColor(0xffffff)
        switch plan.kind {
        case "unlock":
            let source = plan.text as NSString
            let mark = source.range(of: "#")
            guard mark.location != NSNotFound else { return ChatTextSpans(plan.text, color: .white, font: .medium(.text)) }
            return ChatTextSpans(source.substring(to: mark.location), color: .white, font: .medium(.text))
                .appending(.embedded(LocalAnimatedSticker.star_currency_new.file, color: .white, font: .normal(.text)))
                .appending(ChatTextSpans(source.substring(from: NSMaxRange(mark)), color: .white, font: .medium(.text)))
        case "price":
            let composer = ChatTextComposer(plan.text, color: white, font: .normal(.small))
            composer.insertEmbedded(.bundled(name: XTR_ICON, color: white, resize: false), for: clown)
            return composer.spans(color: white)
        default:
            return ChatTextSpans(plan.text, color: white, font: .normal(.small))
        }
    }

    static func buy(_ media: TelegramMediaPaidContent, messageId: MessageId, image: TelegramMediaImage, payment: ChatPaidMediaPurchase, interaction: ChatInteraction) {
        let videoCount = media.extendedMedia.filter {
            switch $0 {
            case let .full(media):
                return media is TelegramMediaFile
            case let .preview(_, _, videoDuration):
                return videoDuration != nil
            }
        }.count
        let photoCount = media.extendedMedia.count - videoCount
        let origin = interaction.captureAnalyticsContext(sourcePeerId: messageId.peerId)
        payment.open(context: interaction.interactionContext, messageId: messageId, image: image, photoCount: photoCount, videoCount: videoCount, analyticsContext: origin,
                     progress: LoomSpinnerBinding.current ?? interaction.messageProgress(messageId))
    }
}

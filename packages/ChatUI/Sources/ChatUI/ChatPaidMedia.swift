import Cocoa
import TelegramCore
import Postbox
import TGUIKit
import LocalAnimations
import StarsUI
import TelegramUtils
import InlineStickerLayer

enum ChatPaidMediaItem {
    struct Full {
        let arguments: TransformImageArguments
        let media: Media
        let viewType: ChatMediaContentView.Type
        let position: LayoutPositionFlags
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

func makePaidPreviewItem(media: TelegramExtendedMedia, rect: CGRect, position: LayoutPositionFlags, bubble: ImageCorners?) -> ChatPaidMediaItem {
    let corners = ImageCorners.chatMedia(position, bubble: bubble)

    switch media {
    case let .preview(dimensions, immediateThumbnailData, _):
        let arguments = TransformImageArguments(corners: corners, imageSize: dimensions?.size ?? rect.size, boundingSize: rect.size, intrinsicInsets: NSEdgeInsets())
        return .preview(ChatPaidMediaItem.Preview(arguments: arguments, image: .init(imageId: .init(namespace: 0, id: 0), representations: [], immediateThumbnailData: immediateThumbnailData, reference: nil, partialReference: nil, flags: []), rect: rect))
    case let .full(media):
        
        var size: NSSize
        if let media = media as? TelegramMediaImage {
            size = media.representationForDisplayAtSize(.init(width: 1280, height: 1280))?.dimensions.size ?? rect.size
        } else if let file = media as? TelegramMediaFile {
            size = file.dimensions?.size ?? rect.size
        } else {
            size = rect.size
        }
        
        let arguments = TransformImageArguments(corners: corners, imageSize: size, boundingSize: rect.size, intrinsicInsets: NSEdgeInsets())

        return .full(ChatPaidMediaItem.Full(arguments: arguments, media: media, viewType: ChatLayoutUtils.contentNode(for: media), position: position, rect: rect))
    }
    
}

enum ChatPaidMedia {
    static func badgeLayout(_ message: Message, media: TelegramMediaPaidContent) -> TextViewLayout {
        let text = NSMutableAttributedString()
        if messageMainPeer(.init(message))?._asPeer().isAdmin == true {
            text.append(string: "\(clown) \(media.amount)", color: NSColor(0xffffff), font: .normal(.small))
            text.insertEmbedded(.embedded(name: XTR_ICON, color: NSColor(0xffffff), resize: false), for: clown)
        } else {
            text.append(string: L.paidMedia.statusPurchased, color: NSColor(0xffffff), font: .normal(.small))
        }
        let layout = TextViewLayout(text)
        layout.measure(width: .greatestFiniteMagnitude)
        return layout
    }

    static func unlockLayout(_ media: TelegramMediaPaidContent) -> TextViewLayout {
        let attr = NSMutableAttributedString()
        attr.append(string: L.paidMedia.unlockFor(Int(media.amount)), color: .white, font: .medium(.text))
        attr.insertEmbedded(.embeddedAnimated(LocalAnimatedSticker.star_currency_new.file), for: "#")
        let layout = TextViewLayout(attr)
        layout.measure(width: .greatestFiniteMagnitude)
        return layout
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
        let count = StarPurchaseType.PaidMediaCount(photoCount: media.extendedMedia.count - videoCount, videoCount: videoCount)
        let origin = interaction.captureAnalyticsContext(sourcePeerId: messageId.peerId)
        payment.open(context: interaction.interactionContext, messageId: messageId, image: image, count: count, analyticsContext: origin)
    }
}

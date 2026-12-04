import Cocoa
import CurrencyFormat
import Localization
import Postbox
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

struct ChatCompactInvoiceCard {
    struct Source {
        let message: Message
        let media: TelegramMediaInvoice
        let string: NSAttributedString
        let decorations: ChatCompactTextLayout.Decorations?
        let interactions: TextViewInteractions
        let paymentText: String?
        let photoSize: CGSize?
    }

    static let mediaBubbleCornerInset: CGFloat = 1
    static let maxPhotoHeight: CGFloat = 200
    static let textTopOffset: CGFloat = 14

    let source: Source
    let width: CGFloat
    let corners: ImageCorners
    let text: ChatHostSelectableText
    let arguments: TransformImageArguments?
    let contentSize: CGSize
    let lastLineWidth: CGFloat
    var isList = false

    static func handles(_ message: Message) -> Bool {
        guard message.media.count == 1, let media = message.media.first as? TelegramMediaInvoice else { return false }
        return media.extendedMedia == nil
    }

    private static func photoSize(_ photo: TelegramMediaWebFile) -> CGSize? {
        for attribute in photo.attributes {
            if case let .ImageSize(size) = attribute { return size.size }
        }
        return nil
    }

    static func source(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isList: Bool = false) -> Source? {
        guard handles(message), let media = message.media.first as? TelegramMediaInvoice else { return nil }
        let chat = presentation.chat
        let textColor = chat.textColor(isIncoming, !isList)
        let attr = NSMutableAttributedString()
        _ = attr.append(string: media.title, color: chat.linkColor(isIncoming, !isList), font: .medium(.text))
        if media.currency != XTR {
            _ = attr.append(string: "\n")
        }
        if media.receiptMessageId != nil {
            var title = L.checkout.receiptTitle.uppercased()
            if media.flags.contains(.isTest) {
                title += " (Test)"
            }
            _ = attr.append(string: title, color: textColor, font: .medium(.text))
        } else if media.currency != XTR {
            _ = attr.append(string: formatCurrencyAmount(media.totalAmount, currency: media.currency), color: textColor, font: .medium(.text))
            _ = attr.append(string: " ")
            var title = L.message.invoiceLabel.uppercased()
            if media.flags.contains(.isTest) {
                title += " (Test)"
            }
            _ = attr.append(string: title, color: textColor, font: .medium(.text))
        }
        if !media.description.isEmpty {
            _ = attr.append(string: "\n")
            _ = attr.append(string: media.description, color: textColor, font: .normal(.text))
        }
        ChatHistoryLink.detectLinks(attr, type: [.Links], context: interaction.interactionContext, color: chat.linkColor(isIncoming, !isList))
        let interactions = LinkHooks.shared.globalLinkExecutor()
        let decorations: ChatCompactTextLayout.Decorations? = ChatCompactTextItem.plain(attr) ? nil
            : .init(strokeLinks: false, isDomainLink: interactions.isDomainLink, vouchedKeys: ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities]), highlight: nil)
        let string = decorations.map { ChatCompactTextLayout.plainValues(attr, keeping: $0.vouchedKeys) } ?? attr
        var paymentText: String?
        outer: for attribute in message.attributes {
            if let attribute = attribute as? ReplyMarkupMessageAttribute {
                for row in attribute.rows {
                    for button in row.buttons {
                        if case .payment = button.action {
                            paymentText = button.title
                            break outer
                        }
                    }
                }
                break
            }
        }
        return Source(message: message, media: media, string: string, decorations: decorations, interactions: interactions, paymentText: paymentText,
                      photoSize: media.photo.flatMap(photoSize))
    }

    static func make(_ source: Source, blockWidth: CGFloat, corners: ImageCorners) -> Self? {
        guard blockWidth.isFinite, blockWidth > 0 else { return nil }
        var contentSize = NSMakeSize(blockWidth, 0)
        var arguments: TransformImageArguments?
        if let size = source.photoSize {
            contentSize = size.aspectFitted(NSMakeSize(blockWidth, maxPhotoHeight))
            arguments = TransformImageArguments(corners: corners, imageSize: size, boundingSize: contentSize, intrinsicInsets: NSEdgeInsets())
        }
        let maxWidth = contentSize.width - ChatCompactRowGeometry.innerInset
        guard maxWidth > 0, let host = ChatCompactTextLayout.body(source.string, maxWidth: maxWidth, decorations: source.decorations) else { return nil }
        let lastLineWidth = ChatCompactRowGeometry.lastLine(host)?.width ?? maxWidth
        let text = ChatHostSelectableText(host: host, string: source.string, interactions: source.interactions, mayItems: false)
        if arguments == nil {
            contentSize.width = text.layoutSize.width
        } else {
            contentSize.height += ChatCompactRowGeometry.topOffset
        }
        contentSize.height += text.layoutSize.height
        return Self(source: source, width: blockWidth, corners: corners, text: text, arguments: arguments, contentSize: contentSize, lastLineWidth: lastLineWidth)
    }

    static func makeList(_ source: Source, blockWidth: CGFloat) -> Self? {
        guard blockWidth.isFinite, blockWidth > 0 else { return nil }
        var contentSize = NSMakeSize(blockWidth, 0)
        var arguments: TransformImageArguments?
        let corners = ImageCorners.chatMedia([], bubble: messageBubbleCorners(incoming: true, neighbors: .extracted, inset: 1))
        if let size = source.photoSize {
            contentSize = size.aspectFitted(NSMakeSize(blockWidth, maxPhotoHeight))
            arguments = TransformImageArguments(corners: corners, imageSize: size, boundingSize: contentSize, intrinsicInsets: NSEdgeInsets())
        }
        guard contentSize.width > 0, let host = ChatCompactTextLayout.body(source.string, maxWidth: contentSize.width, decorations: source.decorations) else { return nil }
        let text = ChatHostSelectableText(host: host, string: source.string, interactions: source.interactions, mayItems: false)
        if arguments == nil {
            contentSize.width = text.layoutSize.width
        } else {
            contentSize.height += ChatCompactRowGeometry.listTopOffset
        }
        contentSize.height += text.layoutSize.height
        return Self(source: source, width: blockWidth, corners: corners, text: text, arguments: arguments, contentSize: contentSize,
                    lastLineWidth: ChatCompactRowGeometry.lastLine(host)?.width ?? 0, isList: true)
    }

    static func corners(isIncoming: Bool, neighbors: MessageBubbleImageNeighbors, hasHeader: Bool) -> ImageCorners {
        ImageCorners.chatMedia(hasHeader ? [] : [.top, .left, .right],
                               bubble: messageBubbleCorners(incoming: isIncoming, neighbors: neighbors, inset: mediaBubbleCornerInset))
    }

    var topOffset: CGFloat {
        arguments != nil ? ChatCompactRowGeometry.topOffset : Self.textTopOffset
    }

    func drawn() -> ChatLoomDrawnInvoice.Card {
        let fullFilled = arguments != nil && !isList
        return ChatLoomDrawnInvoice.Card(message: source.message, media: source.media, arguments: arguments, paymentText: source.paymentText, text: text,
                                         textLines: true, contentSize: contentSize,
                                         originShift: fullFilled ? -ChatCompactRowGeometry.bubbleInset + Self.mediaBubbleCornerInset : 0,
                                         elementsContentInset: fullFilled ? ChatCompactRowGeometry.bubbleInset : 0,
                                         innerInset: ChatHistoryMetrics.defaultContentInnerInset)
    }
}

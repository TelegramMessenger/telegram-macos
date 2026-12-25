import PlatformServices
import ChatCore
import ChatDrawnRows
import CurrencyFormat
import Postbox
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import LoomUI; import FoundationUtils
import InputView
import ChatModeTypes

public struct ChatCompactInvoiceCard {
    public struct Source {
        public let message: Message
        public let media: TelegramMediaInvoice
        public let text: ChatTextSpans
        public let interactions: TextViewInteractions
        public let photoSize: CGSize?
    }

    public static let mediaBubbleCornerInset: CGFloat = 1
    public static let maxPhotoHeight: CGFloat = 200
    public static let textTopOffset: CGFloat = 14

    public let source: Source
    public let width: CGFloat
    public let corners: LoomImageOptions
    public let text: ChatHostSelectableText
    public let arguments: TransformImageArguments?
    public let contentSize: CGSize
    public let lastLineWidth: CGFloat
    public var isList = false

    public static func handles(_ message: Message) -> Bool {
        guard message.media.count == 1, let media = message.media.first as? TelegramMediaInvoice else { return false }
        return media.extendedMedia == nil
    }

    private static func photoSize(_ photo: TelegramMediaWebFile) -> CGSize? {
        for attribute in photo.attributes {
            if case let .ImageSize(size) = attribute { return size.size }
        }
        return nil
    }

    public static func source(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isList: Bool = false) -> Source? {
        guard handles(message), let media = message.media.first as? TelegramMediaInvoice else { return nil }
        let chat = presentation.chat
        let textColor = chat.bubble(isIncoming, !isList).text
        let linkColor = chat.bubble(isIncoming, !isList).link
        var segments: [ChatTextSpans.Segment] = [.init(media.title, color: linkColor, font: .medium(.text))]
        if media.currency != XTR {
            segments.append(.init("\n", font: .normal(.text)))
        }
        if media.receiptMessageId != nil {
            var title = L.checkout.receiptTitle.uppercased()
            if media.flags.contains(.isTest) {
                title += " (Test)"
            }
            segments.append(.init(title, font: .medium(.text)))
        } else if media.currency != XTR {
            var title = L.message.invoiceLabel.uppercased()
            if media.flags.contains(.isTest) {
                title += " (Test)"
            }
            segments += [.init(formatCurrencyAmount(media.totalAmount, currency: media.currency), font: .medium(.text)), .init(" ", font: .normal(.text)),
                         .init(title, font: .medium(.text))]
        }
        if !media.description.isEmpty {
            segments += [.init("\n", font: .normal(.text)), .init(media.description, font: .normal(.text))]
        }
        let linked = ChatTextSpans.linking(segments, links: ChatHistoryLink.linkValues(in: segments.map(\.text).joined(), type: [.Url], context: interaction.interactionContext),
                                           color: linkColor)
        let text = ChatTextSpans(segments: linked, color: textColor, font: .normal(.text))
        let interactions: TextViewInteractions = LinkHooks.shared.globalLinkExecutor()
        return Source(message: message, media: media, text: text, interactions: interactions,
                      photoSize: media.photo.flatMap(photoSize))
    }

    public static func make(_ source: Source, blockWidth: CGFloat, corners: LoomImageOptions) -> Self? {
        make(source, blockWidth: blockWidth, corners: corners, isList: false)
    }

    public static func makeList(_ source: Source, blockWidth: CGFloat) -> Self? {
        let corners = LoomImageOptions.chatMedia([], bubble: messageBubbleCorners(incoming: true, neighbors: .extracted, inset: 1))
        return make(source, blockWidth: blockWidth, corners: corners, isList: true)
    }

    private static func make(_ source: Source, blockWidth: CGFloat, corners: LoomImageOptions, isList: Bool) -> Self? {
        guard blockWidth.isFinite, blockWidth > 0 else { return nil }
        var contentSize = CGSize(width: blockWidth, height: 0)
        let arguments = source.photoSize.map { size in
            contentSize = size.aspectFitted(CGSize(width: blockWidth, height: maxPhotoHeight))
            return TransformImageArguments(corners: corners, imageSize: size, boundingSize: contentSize)
        }
        let maxWidth = isList ? contentSize.width : contentSize.width - ChatCompactRowGeometry.innerInset
        guard maxWidth > 0, let text = ChatHostSelectableText(source.text, width: maxWidth, interactions: source.interactions) else { return nil }
        let lastLineWidth = ChatCompactRowGeometry.lastLine(text.host)?.width ?? (isList ? 0 : maxWidth)
        if arguments == nil {
            contentSize.width = text.layoutSize.width
        } else {
            contentSize.height += isList ? ChatCompactRowGeometry.listTopOffset : ChatCompactRowGeometry.topOffset
        }
        contentSize.height += text.layoutSize.height
        return Self(source: source, width: blockWidth, corners: corners, text: text, arguments: arguments, contentSize: contentSize,
                    lastLineWidth: lastLineWidth, isList: isList)
    }

    public static func corners(isIncoming: Bool, neighbors: MessageBubbleImageNeighbors, hasHeader: Bool) -> LoomImageOptions {
        LoomImageOptions.chatMedia(hasHeader ? [] : .top,
                               bubble: messageBubbleCorners(incoming: isIncoming, neighbors: neighbors, inset: mediaBubbleCornerInset))
    }

    public var topOffset: CGFloat {
        arguments != nil ? ChatCompactRowGeometry.topOffset : Self.textTopOffset
    }

    public func draw(chrome: inout ChatLoomDrawnChrome) -> ChatLoomTextBubble? {
        let inset = arguments != nil && !isList ? ChatCompactRowGeometry.bubbleInset : 0
        let origin = CGPoint(x: chrome.content.minX + (isList || arguments == nil ? 0 : Self.mediaBubbleCornerInset - inset), y: chrome.content.minY)
        chrome.anchor("invoice", CGRect(origin: origin, size: contentSize))
        var point = CGPoint(x: origin.x + inset, y: origin.y)
        if let photo = source.media.photo, let arguments {
            let bounds = CGRect(origin: origin, size: arguments.boundingSize)
            guard ChatLoomDrawnChrome.valid(bounds) else { return nil }
            let name = ChatLoomDrawnInvoiceImages.photo(photo, message: source.message, arguments: arguments)
            guard chrome.element(.source("invoicePhoto", name, bounds, mode: "stretch")) else { return nil }
            chrome.anchor("invoice:media", bounds)
            point.y += bounds.height + ChatHistoryMetrics.defaultContentInnerInset
        }
        guard let body = chrome.body(text, at: point) else { return nil }
        return chrome.bubble(body: body)
    }
}

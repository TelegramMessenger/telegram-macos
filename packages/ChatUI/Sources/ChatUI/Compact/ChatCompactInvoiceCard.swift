import PlatformServices
import ChatCore
import CurrencyFormat
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import LoomUI; import FoundationUtils
import InputView
import ChatModeTypes

struct ChatCompactInvoiceCard {
    struct Source {
        let message: EngineMessage
        let media: TelegramMediaInvoice
        let text: ChatTextSpans
        let interactions: TextViewInteractions
        let photoSize: CGSize?
    }

    static let mediaBubbleCornerInset: CGFloat = 1
    static let maxPhotoHeight: CGFloat = 200
    static let textTopOffset: CGFloat = 14

    let source: Source
    let width: CGFloat
    let corners: LoomImageOptions
    let text: ChatHostSelectableText
    let arguments: TransformImageArguments?
    let contentSize: CGSize
    let lastLineWidth: CGFloat
    var isList = false

    static func handles(_ message: EngineMessage) -> Bool {
        guard message.media.count == 1, let media = message.media.first as? TelegramMediaInvoice else { return false }
        return media.extendedMedia == nil
    }

    private static func photoSize(_ photo: TelegramMediaWebFile) -> CGSize? {
        for attribute in photo.attributes {
            if case let .ImageSize(size) = attribute { return size.size }
        }
        return nil
    }

    static func source(_ message: EngineMessage, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isList: Bool = false) -> Source? {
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
        let linked = ChatTextSpans.linking(segments, links: linkValues(in: segments.map(\.text).joined(), type: [.Url], context: interaction.interactionContext),
                                           color: linkColor)
        let text = ChatTextSpans(segments: linked, color: textColor, font: .normal(.text))
        let interactions: TextViewInteractions = LinkHooks.globalLinkExecutor()
        return Source(message: message, media: media, text: text, interactions: interactions,
                      photoSize: media.photo.flatMap(photoSize))
    }

    static func make(_ source: Source, blockWidth: CGFloat, corners: LoomImageOptions) -> Self? {
        make(source, blockWidth: blockWidth, corners: corners, isList: false)
    }

    static func makeList(_ source: Source, blockWidth: CGFloat) -> Self? {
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

    static func corners(isIncoming: Bool, neighbors: MessageBubbleImageNeighbors, hasHeader: Bool) -> LoomImageOptions {
        LoomImageOptions.chatMedia(hasHeader ? [] : .top,
                               bubble: messageBubbleCorners(incoming: isIncoming, neighbors: neighbors, inset: mediaBubbleCornerInset))
    }

    var topOffset: CGFloat {
        arguments != nil ? ChatCompactRowGeometry.topOffset : Self.textTopOffset
    }

    func draw(chrome: inout ChatLoomDrawnChrome) -> ChatLoomTextBubble? {
        let inset = arguments != nil && !isList ? ChatCompactRowGeometry.bubbleInset : 0
        let origin = CGPoint(x: chrome.content.minX + (isList || arguments == nil ? 0 : Self.mediaBubbleCornerInset - inset), y: chrome.content.minY)
        chrome.anchor("invoice", CGRect(origin: origin, size: contentSize))
        var point = CGPoint(x: origin.x + inset, y: origin.y)
        if let photo = source.media.photo, let arguments {
            let bounds = CGRect(origin: origin, size: arguments.boundingSize)
            guard ChatLoomDrawnChrome.valid(bounds) else { return nil }
            let name = ChatLoomDrawnInvoiceImages.photo(photo, message: source.message._asMessage(), arguments: arguments)
            guard chrome.element(.source("invoicePhoto", name, bounds, mode: "stretch")) else { return nil }
            chrome.anchor("invoice:media", bounds)
            point.y += bounds.height + ChatHistoryMetrics.defaultContentInnerInset
        }
        guard let body = chrome.body(text, at: point) else { return nil }
        return chrome.bubble(body: body)
    }
}

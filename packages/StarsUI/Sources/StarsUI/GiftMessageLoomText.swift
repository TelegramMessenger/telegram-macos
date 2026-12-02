import AppKit
import InlineStickerLayer
import InputTextView
import LoomCore
import LoomUI
import TelegramContext
import InlineStickers
import TelegramTheme
import TelegramUtils
import TGUIKit
import UniqueGiftBackground

public typealias GiftMessage = GiftMessageLayout

final class GiftMessageLoomText {
    struct Layout {
        let size: CGSize
        let bubble: CGSize
        let spans: Value
        let accessibility: String

        var fields: [String: Value] {
            [
                "spans": spans,
                "textWidth": .double(size.width),
                "textHeight": .double(size.height),
                "bubbleWidth": .double(bubble.width),
                "bubbleHeight": .double(bubble.height),
                "accessibility": .string(accessibility),
            ]
        }
    }

    private static let id = "giftMessageBody"
    private static let horizontalInsets = GiftMessage.tailWidth + GiftMessage.insets.left + GiftMessage.insets.right
    static let widthInsets = GiftMessage.avatarSize + GiftMessage.avatarSpacing + horizontalInsets
    private static let verticalInsets = GiftMessage.insets.top + GiftMessage.insets.bottom

    private let registry: LoomHostText
    private var markers: [String: (InlineStickerItem, NSColor)] = [:]

    init(registry: LoomHostText) {
        self.registry = registry
    }

    func layout(_ text: NSAttributedString, width: CGFloat, minimumHeight: CGFloat, minimumFont: NSFont? = nil) -> Layout {
        let content = LoomCaptionContent(text)
        let shape = minimumFont == nil ? content.measure(width: width, lineLimit: nil) : Self.balanced(content, width: width)
        let spoilerBounds = CGRect(x: 0, y: 0, width: shape.size.width + 4, height: shape.size.height + 6)
        let presentation = LoomCaptionSurface.Presentation()
        presentation.spoilersVisible = true
        let surface = LoomCaptionSurface(content: content, shape: shape, presentation: presentation,
                                         spoilerCanvasSize: spoilerBounds.size,
                                         usesNativeBlockArtwork: true, includesLinks: false)
        let spoilerRanges = shape.lines.flatMap { line in
            content.spoilers.compactMap { $0.intersection(line.range) }
        }
        let spoilers = zip(spoilerRanges, surface.spoilerRects).map { (range: $0, rect: $1) }
        let accessibility = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(text))
        var spans: [Value] = []
        markers.removeAll(keepingCapacity: true)
        if let hosted = surface.hosted {
            let emojis: [(range: NSRange, id: String, rect: CGRect)] = content.marks.compactMap { mark in
                guard let item = mark.value as? InlineStickerItem, case let .attribute(emoji) = item.source,
                      let rect = hosted.embeddedRect(for: mark.range), rect.width > 10 else { return nil }
                let color = text.attribute(.foregroundColor, at: text.length - 1, effectiveRange: nil) as? NSColor ?? theme.colors.text
                let id = "giftMessage.\(emoji.fileId).\(mark.range.location).\(StarGiftLoomFormat.hex(emoji.color ?? color))"
                markers[id] = (item, color)
                return (mark.range, id, rect)
            }
            let withMarkers = LoomHostTextLayout(lines: hosted.lines, origins: hosted.origins, size: hosted.size,
                                                lineHeight: hosted.lineHeight, string: content.shaped,
                                                paletteIdentity: 0, supported: true, fills: hosted.fills,
                                                spoilers: spoilers, spoilerColor: theme.colors.text.cgColor,
                                                emojis: emojis, decoration: hosted.decoration, spoilerMaskBounds: spoilerBounds)
            let generation = registry.register(Self.id, (withMarkers ?? hosted).withFixedColors())
            spans = [.record(["text": .string(accessibility), "host": .string(Self.id), "gen": .int(Int(generation))])]
        } else {
            registry.unregister(Self.id)
        }

        let minimumWidth = minimumFont.flatMap { font in
            TextSystem.shapeAttributedText(NSAttributedString(string: "123", attributes: [.font: font]),
                                          maxWidth: .greatestFiniteMagnitude, alignment: .leading)?.size.width
        } ?? 0
        let bubble = CGSize(width: Self.horizontalInsets + max(minimumWidth, shape.size.width),
                            height: max(minimumHeight, Self.verticalInsets + shape.size.height))
        return Layout(size: shape.size, bubble: bubble, spans: .list(spans), accessibility: accessibility)
    }

    func clear() {
        registry.unregister(Self.id)
        markers.removeAll()
    }

    func makeInlineMedia(_ id: String, size: CGSize, context: any AccountContextProtocol) -> LoomInlineMedia? {
        guard let (item, textColor) = markers[id], case let .attribute(emoji) = item.source else { return nil }
        let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                             emoji: emoji, size: size, playPolicy: item.playPolicy ?? .loop, textColor: textColor)
        return GiftInlineSticker(sticker, context: context)
    }

    private static func balanced(_ content: LoomCaptionContent, width: CGFloat) -> TextSystem.AttributedParagraphShape {
        let initial = content.measure(width: width, lineLimit: nil)
        guard initial.lines.count > 1, let last = initial.lines.last else { return initial }
        var best = initial
        var bestDifference = initial.size.width - last.frame.width
        var candidateWidth = width - 8
        while candidateWidth > 0 {
            let trial = content.measure(width: candidateWidth, lineLimit: nil)
            guard let last = trial.lines.last, trial.lines.count <= initial.lines.count else { break }
            let difference = trial.size.width - last.frame.width
            if difference < bestDifference {
                best = trial
                bestDifference = difference
            }
            candidateWidth -= 8
        }
        return best
    }
}

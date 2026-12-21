import AppKit
import CoreText
import InlineStickerLayer
import InputTextView
import LoomUI
import LottiePlayer
import TelegramTheme
import LoomAppKit; import Colors; import ColorEquality
import InputView

public struct ChatLoomPreparedText {
    let layout: TelegramTextLayout
    let interactions: TextViewInteractions
    let strokeLinks: Bool
    let spoilerColor: NSColor?
    private let emojiMinWidth: CGFloat
    private let emojiPolicy: LottiePlayPolicy?

    private var value: ChatTextValue { layout.value }
    private var lines: [TelegramTextLayout.Shape.Line] { layout.lines }

    public init(_ layout: TelegramTextLayout, interactions: TextViewInteractions, strokeLinks: Bool = false,
                spoilerColor: NSColor? = nil, emojiMinWidth: CGFloat = 10) {
        self.layout = layout
        self.interactions = interactions
        self.strokeLinks = strokeLinks
        self.spoilerColor = spoilerColor
        self.emojiMinWidth = emojiMinWidth
        emojiPolicy = nil
    }

    init(_ label: TelegramTextLayout, emojiPolicy: LottiePlayPolicy? = nil) {
        layout = label
        interactions = label.interactions
        strokeLinks = label.strokeLinks
        spoilerColor = label.spoilerColor
        emojiMinWidth = 10
        self.emojiPolicy = emojiPolicy
    }

    public func selectable(fold: ChatLoomDrawnTextFold? = nil, mayItems: Bool = true,
                           selectText: NSColor? = nil) -> ChatHostSelectableText? {
        guard let host = hostLayout(fold: fold) else { return nil }
        let source = ChatHostSelectableText(host: host, value: value, interactions: interactions, mayItems: mayItems,
                                            alwaysStaticItems: true, selectText: selectText)
        source.markPrepared(.init(size: layout.size, quotes: layout.quotes, foldIndex: fold?.index, families: families(fold: fold)))
        return source
    }

    private func families(fold: ChatLoomDrawnTextFold?) -> ChatLoomBubbleFamilies {
        let used = ChatLoomTextBubble.richTextFamilies(value)
        return fold?.canReveal == true ? used.union(.richText) : used
    }

    func hostLayout(fold: ChatLoomDrawnTextFold? = nil, drawingSize: CGSize? = nil, drawsEmoji: Bool = true) -> LoomHostTextLayout? {
        let size = layout.size
        let quotes = layout.quotes
        let features = ChatLoomHostTextFeatures.configured
        guard !lines.isEmpty, layout.shape.lineHeight.isFinite, layout.shape.lineHeight > 0,
              ChatLoomTextBubble.valid(CGRect(origin: .zero, size: size)),
              ChatLoomTextBubble.valid(CGRect(origin: .zero, size: drawingSize ?? size)),
              quotes.allSatisfy({ features.contains($0.isCode ? .code : .quotes) && ChatLoomDrawnHostText.valid($0.frame) }),
              layout.embeddedItems.isEmpty || features.contains(.emoji),
              !layout.hasCutout || features.contains(.layout),
              fold?.canReveal != true || features.contains(.folding) else { return nil }

        let origins = layout.glyphOrigins(drawingSize: drawingSize)
        guard origins.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let spoilers = spoilerRects(fold: fold)
        guard spoilers.isEmpty || features.contains(.spoilers) else { return nil }
        let emojis = drawsEmoji ? ChatLoomDrawnHostText.emojis(layout.embeddedItems, in: layout, fold: fold,
                                                                    minWidth: emojiMinWidth, policy: emojiPolicy) : []
        return LoomHostTextLayout(lines: lines.map(\.line), origins: origins, size: fold?.size ?? size,
                                  lineHeight: layout.shape.lineHeight, string: layout.label.string, paletteIdentity: 0, supported: true,
                                  fills: decorationFills(origins: origins), backgroundFills: linkStrokeFills(), vouchedKeys: ChatLoomTextBubble.AttributeKeys.prepared,
                                  spoilers: spoilers, spoilerColor: spoilers.isEmpty ? nil : spoilerColor?.withAlphaComponent(1).cgColor, emojis: emojis,
                                  decoration: ChatLoomDrawnTextPainter.make(quotes: quotes, fold: fold)?.decoration)
    }

    private func decorationFills(origins: [CGPoint]) -> [(rect: CGRect, color: CGColor)] {
        layout.shape.decorations.map { decoration in
            let baseline = lines[decoration.line].frame.minY
            let y = decoration.kind == .strikethrough ? baseline - decoration.frame.height / 2 : baseline + 1
            let rect = CGRect(x: origins[decoration.line].x + decoration.frame.minX, y: y, width: decoration.frame.width, height: .borderSize)
            return (rect, (decoration.color ?? presentation.colors.text).cgColor)
        }
    }

    func spoilerRects(fold: ChatLoomDrawnTextFold? = nil) -> [(range: NSRange, rect: CGRect)] {
        guard spoilerColor != nil else { return [] }
        var result: [(range: NSRange, rect: CGRect)] = []
        let clip = fold.flatMap { $0.clip == nil ? nil : CGRect(origin: .zero, size: $0.size) }
        for range in value.spoilerRanges {
            for (_, frame) in layout.shape.coverRects(for: range) where ChatLoomDrawnHostText.valid(frame) {
                let visible = clip.map { frame.intersection($0) } ?? frame
                if !visible.isNull, !visible.isEmpty { result.append((range, visible)) }
            }
        }
        return result.sorted { $0.rect.minY < $1.rect.minY || ($0.rect.minY == $1.rect.minY && $0.range.location < $1.range.location) }
    }

    private func linkStrokeFills() -> [(rect: CGRect, color: CGColor)] {
        guard strokeLinks else { return [] }
        var result: [(rect: CGRect, color: CGColor)] = []
        let text = value
        for (range, value) in text.linkRuns {
            guard interactions.isDomainLink(value, text.substring(range)) else { continue }
            let color = layout.ink(at: range.location) ?? theme.colors.link
            for line in lines {
                guard let intersection = range.intersection(line.range), intersection.length > 0 else { continue }
                let start = Self.leadingOffset(of: intersection, in: line)
                let end = ceil(CTLineGetOffsetForStringIndex(line.line, NSMaxRange(intersection), nil))
                let rtlOffset = line.isRightToLeft ? layout.size.width - line.frame.width : 0
                let frame = CGRect(x: line.frame.minX + start + rtlOffset, y: line.frame.minY + 1, width: end - start, height: 1)
                result.append((frame, color.cgColor))
            }
        }
        return result
    }

    private static func leadingOffset(of range: NSRange, in line: TelegramTextLayout.Shape.Line) -> CGFloat {
        range.location == line.range.location ? 0 : floor(CTLineGetOffsetForStringIndex(line.line, range.location, nil))
    }
}

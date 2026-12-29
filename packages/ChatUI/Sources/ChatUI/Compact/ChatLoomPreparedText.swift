import Foundation
import LoomCore; import PlatformServices
import InlineStickerLayer
import LoomUI
import LottiePlayer
import TelegramTheme

struct ChatLoomPreparedText {
    let layout: TelegramTextLayout
    let interactions: TextViewInteractions
    let strokeLinks: Bool
    let spoilerColor: PlatformColor?
    private let emojiMinWidth: CGFloat
    private let emojiPolicy: LottiePlayPolicy?

    private var value: ChatTextValue { layout.value }
    private var spoilerRanges: [NSRange] { spoilerColor == nil ? [] : value.spoilerRanges }

    init(_ layout: TelegramTextLayout, interactions: TextViewInteractions, strokeLinks: Bool = false,
                spoilerColor: PlatformColor? = nil, emojiMinWidth: CGFloat = 10) {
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

    func selectable(fold: ChatLoomDrawnTextFold? = nil, mayItems: Bool = true,
                           selectText: PlatformColor? = nil) -> ChatHostSelectableText? {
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
        let quotes = layout.quotes, items = layout.embeddedItems
        let prepared = BubblePreparedText(shape: layout.shape, string: layout.label.string, quotes: quotes.map { ($0.frame, $0.isCode) },
                                          emojis: ChatLoomDrawnHostText.placements(items), spoilers: spoilerRanges, hasCutout: layout.hasCutout,
                                          features: ChatLoomHostTextFeatures.configured, size: layout.size)
        lazy var emojiColor = layout.ink(at: layout.label.length - 1) ?? theme.colors.text
        return prepared.hostLayout(fold: fold, drawingSize: drawingSize, drawsEmoji: drawsEmoji, emojiMinWidth: emojiMinWidth, borderSize: .borderSize,
                                   vouchedKeys: ChatLoomTextBubble.AttributeKeys.prepared, ink: presentation.colors.text.cgColor,
                                   spoilerColor: spoilerColor?.withAlphaComponent(1).cgColor,
                                   origins: { layout.glyphOrigins(drawingSize: drawingSize) },
                                   emojiId: { index in
                                       (items[index].value as? InlineStickerItem).flatMap { ChatLoomDrawnInlineEmoji.register($0, textColor: emojiColor, policy: emojiPolicy) }
                                   },
                                   linkStrokes: linkStrokeFills,
                                   decoration: { ChatLoomDrawnTextPainter.decoration(quotes: quotes, fold: fold) })
    }

    func spoilerRects() -> [(range: NSRange, rect: CGRect)] {
        BubblePreparedText.spoilerRects(spoilerRanges, in: layout.shape, origins: layout.glyphOrigins())
    }

    private func linkStrokeFills() -> [(rect: CGRect, color: LoomColor)] {
        guard strokeLinks else { return [] }
        let text = value
        let links = text.linkRuns.filter { interactions.isDomainLink($0.value, text.substring($0.range)) }.map { link in
            (range: link.range, color: (layout.ink(at: link.range.location) ?? theme.colors.link).cgColor)
        }
        return BubblePreparedText.linkStrokeFills(links, in: layout.shape, origins: layout.glyphOrigins()) { $0.offset(at: $1) }
    }
}

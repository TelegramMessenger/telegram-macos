import Colors
import Foundation
import InlineStickerLayer
import InputView
import ChatModeTypes

public struct ChatLoomFoldedText {
    public typealias Block = (text: ChatHostSelectableText, fold: ChatLoomDrawnTextFold, y: CGFloat)

    private let folded: BubbleFoldedText<ChatHostSelectableText>
    public let families: ChatLoomBubbleFamilies
    public let linkText: ChatDrawnSelectableText?

    public var blocks: [Block] { folded.blocks }
    public var blockRanges: [NSRange] { folded.blockRanges }
    public var size: CGSize { folded.size }
    public var lastLine: TelegramTextLayout.Shape.Line? { folded.lastLine }
    public var lastLineIsBlock: Bool { folded.lastLineIsBlock }
    public var lineCount: Int { folded.lineCount }
    public var selectedRange: NSRange? {
        folded.selectedRange { $0.hasSelectText ? $0.selectedRange.range : nil }
    }

    public init(spans: ChatTextSpans, revealed: Set<Int>, interactions: TextViewInteractions, strokeLinks: Bool,
                spoilerColor: PlatformColor?, mayItems: Bool, selectText: PlatformColor, width: CGFloat,
                identifiesBlocks: Bool = true, thinking: Bool = false) {
        let ranges = spans.quoteSplitRanges
        let paragraphs = ranges.enumerated().map { index, range in
            Paragraph(spans.slice(range), index: index, width: width, revealed: revealed.contains(index))
        }
        self.init(paragraphs: paragraphs, ranges: ranges, interactions: interactions, strokeLinks: strokeLinks, spoilerColor: spoilerColor,
                  mayItems: mayItems, selectText: selectText, identifiesBlocks: identifiesBlocks, thinking: thinking)
    }

    init(paragraphs: [Paragraph], ranges: [NSRange], interactions: TextViewInteractions, strokeLinks: Bool,
                 spoilerColor: PlatformColor?, mayItems: Bool, selectText: PlatformColor, identifiesBlocks: Bool, thinking: Bool) {
        folded = BubbleFoldedText(paragraphs: paragraphs.map(\.block), ranges: ranges, features: ChatLoomHostTextFeatures.configured,
                                  identifiesBlocks: identifiesBlocks, thinking: thinking) { index, fold in
            ChatLoomPreparedText(paragraphs[index].layout, interactions: interactions, strokeLinks: strokeLinks, spoilerColor: spoilerColor)
                .selectable(fold: fold, mayItems: mayItems, selectText: selectText)
        }
        let blocks = folded.blocks
        linkText = blocks.first?.text ?? paragraphs.first.flatMap { paragraph in
            ChatHostSelectableText.menuText(paragraph.layout.value, interactions: interactions, mayItems: mayItems, selectText: selectText)
        }
        let families = blocks.reduce(into: ChatLoomBubbleFamilies()) { $0.formUnion($1.text.preparedText?.families ?? []) }
        self.families = blocks.count > 1 ? families.union(.richText) : families
    }

    struct Paragraph {
        let layout: TelegramTextLayout
        let block: BubbleTextParagraph

        init(_ spans: ChatTextSpans, index: Int, width: CGFloat, revealed: Bool) {
            var collapsable: Bool?
            for block in spans.blocks {
                if case let .quote(value) = block.mark { collapsable = value } else { collapsable = false }
            }
            let measurementWidth = BubbleTextParagraph.measurementWidth(width, wrapsQuote: collapsable != nil)
            self.init(spans.paragraph.layout(width: measurementWidth), marks: .init(spans), index: index, lastQuote: collapsable.map { ($0, BubbleTextParagraph.quoteLineBreakInset) }, revealed: revealed)
        }

        init(_ layout: TelegramTextLayout, marks: ChatLoomDrawnHostText.BlockMarks, index: Int, lastQuote: (collapsable: Bool, inset: CGFloat)?, revealed: Bool) {
            self.layout = layout
            block = BubbleTextParagraph(shape: layout.shape, string: layout.label.string, marks: marks, emojis: ChatLoomDrawnHostText.placements(layout.embeddedItems),
                                        quotes: layout.quotes.map(\.frame), ink: layout.quotes.first.map { PlatformColor($0.colors.main) },
                                        index: index, collapsable: lastQuote?.collapsable, revealed: revealed)
        }
    }
}

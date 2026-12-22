import Colors
import Foundation
import InlineStickerLayer
import InputView
import ChatModeTypes

public struct ChatLoomFoldedText {
    public typealias Block = (text: ChatHostSelectableText, fold: ChatLoomDrawnTextFold, y: CGFloat)

    public let blocks: [Block]
    public let blockRanges: [NSRange]
    public let size: CGSize
    public let lastLine: TelegramTextLayout.Shape.Line?
    public let lastLineIsBlock: Bool
    public let lineCount: Int
    public let families: ChatLoomBubbleFamilies
    public let linkText: ChatDrawnSelectableText?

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
        let blocks = Self.drawnBlocks(paragraphs, identifiesBlocks: identifiesBlocks, thinking: thinking) { layout, fold in
            ChatLoomPreparedText(layout, interactions: interactions, strokeLinks: strokeLinks, spoilerColor: spoilerColor)
                .selectable(fold: fold, mayItems: mayItems, selectText: selectText)
        } ?? []
        let last = paragraphs.last?.layout
        self.blocks = blocks
        linkText = blocks.first?.text ?? paragraphs.first.flatMap { paragraph in
            ChatHostSelectableText.menuText(paragraph.layout.value, interactions: interactions, mayItems: mayItems, selectText: selectText)
        }
        blockRanges = ranges
        size = paragraphs.reduce(into: CGSize.zero) { size, paragraph in
            size.width = max(size.width, paragraph.layout.size.width)
            size.height += paragraph.visibleHeight
        }
        lastLine = last?.lines.last
        lastLineIsBlock = last.map { layout in
            layout.lines.last.map { line in layout.quotes.contains { $0.frame.intersects(line.frame) } } ?? false
        } ?? false
        lineCount = paragraphs.reduce(0) { $0 + $1.layout.lines.count }
        let families = blocks.reduce(into: ChatLoomBubbleFamilies()) { $0.formUnion($1.text.preparedText?.families ?? []) }
        self.families = blocks.count > 1 ? families.union(.richText) : families
    }

    private static func drawnBlocks(_ paragraphs: [Paragraph], identifiesBlocks: Bool, thinking: Bool,
                                    text: (TelegramTextLayout, ChatLoomDrawnTextFold) -> ChatHostSelectableText?) -> [Block]? {
        let features = ChatLoomHostTextFeatures.configured
        let layerBlocks = ChatLoomDrawnHostText.supportsLayeredBlocks(paragraphs.map {
            ($0.marks, $0.layout.embeddedItems, $0.revealed, $0.canReveal, false)
        })
        let usesIDs = identifiesBlocks && paragraphs.contains(where: { $0.wrapsQuote })
        var occurrences: [Int: Int] = [:]
        var blocks: [Block] = []
        var y: CGFloat = 0
        for paragraph in paragraphs {
            let size = CGSize(width: paragraph.layout.size.width, height: paragraph.visibleHeight)
            if paragraphs.count > 1 || paragraph.wrapsQuote {
                guard features.contains(.quotes) || features.contains(.code) else { return nil }
            }
            if size.width == 0 || size.height == 0 {
                guard !paragraph.wrapsQuote, isSpacing(paragraph.layout.label.string) else { return nil }
                y += size.height
                continue
            }
            let fadeOrigin = paragraph.revealed ? nil : paragraph.layout.lines.first.map { $0.frame.maxY + 2 }
            var fold = ChatLoomDrawnTextFold(index: paragraph.index, size: size, isRevealed: paragraph.revealed,
                                             canReveal: paragraph.canReveal, wrapped: paragraph.wrapsQuote,
                                             fadeOrigin: fadeOrigin, layered: layerBlocks)
            if usesIDs {
                fold.blockID = ChatLoomDrawnHostText.blockIdentifier(paragraph.layout.label.string, marks: paragraph.marks, wrapped: paragraph.wrapsQuote, occurrences: &occurrences)
            }
            fold.thinking = thinking
            fold.ink = paragraph.layout.quotes.first.map { PlatformColor($0.colors.main) }
            guard let text = text(paragraph.layout, fold) else { return nil }
            blocks.append((text, fold, y))
            y += size.height
        }
        return blocks
    }

    static func isSpacing(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy {
            CharacterSet.whitespacesAndNewlines.contains($0) || $0.properties.generalCategory == .format
        }
    }

    public var selectedRange: NSRange? {
        var selected: NSRange?
        for block in blocks where block.text.hasSelectText {
            let range = blockRanges[block.fold.index]
            guard let local = block.text.selectedRange.range.intersection(NSRange(location: 0, length: range.length)), local.length > 0 else { continue }
            let global = NSRange(location: range.location + local.location, length: local.length)
            selected = selected.map { NSUnionRange($0, global) } ?? global
        }
        return selected
    }

    struct Paragraph {
        let layout: TelegramTextLayout
        let marks: ChatLoomDrawnHostText.BlockMarks
        let index: Int
        let wrapsQuote: Bool
        let canReveal: Bool
        let revealed: Bool

        var visibleHeight: CGFloat {
            revealed ? layout.size.height : layout.lines[1].frame.maxY + 8
        }

        init(_ spans: ChatTextSpans, index: Int, width: CGFloat, revealed: Bool) {
            var collapsable: Bool?
            for block in spans.blocks {
                if case let .quote(value) = block.mark { collapsable = value } else { collapsable = false }
            }
            let measurementWidth = collapsable == nil ? width : max(width, Self.quoteLineBreakInset + 1)
            self.init(spans.paragraph.layout(width: measurementWidth), marks: .init(spans), index: index, lastQuote: collapsable.map { ($0, Self.quoteLineBreakInset) }, revealed: revealed)
        }

        private static let quoteLineBreakInset: CGFloat = 4 * 2 + 20

        init(_ layout: TelegramTextLayout, marks: ChatLoomDrawnHostText.BlockMarks, index: Int, lastQuote: (collapsable: Bool, inset: CGFloat)?, revealed: Bool) {
            self.index = index
            self.layout = layout
            self.marks = marks
            self.wrapsQuote = lastQuote != nil
            let canReveal = lastQuote?.collapsable == true && !layout.quotes.isEmpty && layout.lines.count > 3
            self.canReveal = canReveal
            self.revealed = revealed || !canReveal
        }
    }
}

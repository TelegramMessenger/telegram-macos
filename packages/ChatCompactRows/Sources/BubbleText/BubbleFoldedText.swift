import Foundation
import LoomCore
import LoomUI
import PlatformServices

public struct BubbleTextMarks {
    public let hasSpoiler: Bool
    public let emojis: [AnyObject]
    public let quotes: [(range: NSRange, isCode: Bool)]

    public init(hasSpoiler: Bool, emojis: [AnyObject], quotes: [(range: NSRange, isCode: Bool)]) {
        self.hasSpoiler = hasSpoiler
        self.emojis = emojis
        self.quotes = quotes
    }
}

public struct BubbleTextParagraph {
    public typealias Shape = TextSystem.AttributedParagraphShape

    public let shape: Shape
    public let string: String
    public let marks: BubbleTextMarks
    public let emojis: [BubbleTextEmoji]
    public let quotes: [CGRect]
    public let ink: PlatformColor?
    public let index: Int
    public let wrapsQuote: Bool
    public let canReveal: Bool
    public let revealed: Bool

    public static let quoteLineBreakInset: CGFloat = 4 * 2 + 20

    public init(shape: Shape, string: String, marks: BubbleTextMarks, emojis: [BubbleTextEmoji] = [], quotes: [CGRect], ink: PlatformColor? = nil,
                index: Int, collapsable: Bool?, revealed: Bool) {
        self.shape = shape
        self.string = string
        self.marks = marks
        self.emojis = emojis
        self.quotes = quotes
        self.ink = ink
        self.index = index
        wrapsQuote = collapsable != nil
        let canReveal = collapsable == true && !quotes.isEmpty && shape.lines.count > 3
        self.canReveal = canReveal
        self.revealed = revealed || !canReveal
    }

    public static func measurementWidth(_ width: CGFloat, wrapsQuote: Bool) -> CGFloat {
        wrapsQuote ? max(width, quoteLineBreakInset + 1) : width
    }

    public var visibleHeight: CGFloat {
        revealed ? shape.size.height : shape.lines[1].frame.maxY + 8
    }

    var isSpacing: Bool {
        string.unicodeScalars.allSatisfy {
            CharacterSet.whitespacesAndNewlines.contains($0) || $0.properties.generalCategory == .format
        }
    }

    func identifier(occurrences: inout [Int: Int]) -> String {
        var hasher = Hasher()
        hasher.combine(string)
        hasher.combine(wrapsQuote)
        if wrapsQuote {
            for quote in marks.quotes {
                hasher.combine(quote.range)
                hasher.combine(quote.isCode)
            }
        }
        let hash = hasher.finalize()
        let occurrence = occurrences[hash, default: 0]
        occurrences[hash] = occurrence + 1
        return "block\(hash):\(occurrence)"
    }

    static func supportsLayers(_ paragraphs: [BubbleTextParagraph]) -> Bool {
        var requiresRevealAction = false
        var hasInlineEmoji = false
        for paragraph in paragraphs {
            let canReveal = paragraph.canReveal
            let inlineEmoji = !paragraph.emojis.isEmpty && paragraph.emojis.allSatisfy(\.playsInline)
            hasInlineEmoji = hasInlineEmoji || inlineEmoji
            guard paragraph.revealed || canReveal, paragraph.emojis.isEmpty || inlineEmoji else { return false }
            let marks = paragraph.marks
            guard !marks.hasSpoiler else { return false }
            if !marks.emojis.isEmpty {
                guard inlineEmoji else { return false }
                let measured = Set(paragraph.emojis.compactMap { $0.identity.map { ObjectIdentifier($0) } })
                guard marks.emojis.allSatisfy({ measured.contains(ObjectIdentifier($0)) }) else { return false }
            }
            if inlineEmoji && (!paragraph.revealed || canReveal || !marks.quotes.isEmpty) { return false }
            requiresRevealAction = requiresRevealAction || canReveal
        }
        if hasInlineEmoji && requiresRevealAction { return false }
        return true
    }
}

public struct BubbleFoldedText<Text> {
    public typealias Block = (text: Text, fold: ChatLoomDrawnTextFold, y: CGFloat)

    public let blocks: [Block]
    public let blockRanges: [NSRange]
    public let size: CGSize
    public let lastLine: BubbleTextParagraph.Shape.Line?
    public let lastLineIsBlock: Bool
    public let lineCount: Int

    public init(paragraphs: [BubbleTextParagraph], ranges: [NSRange], features: ChatLoomHostTextFeatures, identifiesBlocks: Bool = true, thinking: Bool = false,
                text: (_ paragraph: Int, _ fold: ChatLoomDrawnTextFold) -> Text?) {
        blocks = Self.drawnBlocks(paragraphs, features: features, identifiesBlocks: identifiesBlocks, thinking: thinking, text: text) ?? []
        blockRanges = ranges
        size = paragraphs.reduce(into: CGSize.zero) { size, paragraph in
            size.width = max(size.width, paragraph.shape.size.width)
            size.height += paragraph.visibleHeight
        }
        let last = paragraphs.last
        lastLine = last?.shape.lines.last
        lastLineIsBlock = last.map { paragraph in
            paragraph.shape.lines.last.map { line in paragraph.quotes.contains { $0.intersects(line.frame) } } ?? false
        } ?? false
        lineCount = paragraphs.reduce(0) { $0 + $1.shape.lines.count }
    }

    private static func drawnBlocks(_ paragraphs: [BubbleTextParagraph], features: ChatLoomHostTextFeatures, identifiesBlocks: Bool, thinking: Bool,
                                    text: (Int, ChatLoomDrawnTextFold) -> Text?) -> [Block]? {
        let layerBlocks = BubbleTextParagraph.supportsLayers(paragraphs)
        let usesIDs = identifiesBlocks && paragraphs.contains(where: { $0.wrapsQuote })
        var occurrences: [Int: Int] = [:]
        var blocks: [Block] = []
        var y: CGFloat = 0
        for (position, paragraph) in paragraphs.enumerated() {
            let size = CGSize(width: paragraph.shape.size.width, height: paragraph.visibleHeight)
            if paragraphs.count > 1 || paragraph.wrapsQuote {
                guard features.contains(.quotes) || features.contains(.code) else { return nil }
            }
            if size.width == 0 || size.height == 0 {
                guard !paragraph.wrapsQuote, paragraph.isSpacing else { return nil }
                y += size.height
                continue
            }
            let fadeOrigin = paragraph.revealed ? nil : paragraph.shape.lines.first.map { $0.frame.maxY + 2 }
            var fold = ChatLoomDrawnTextFold(index: paragraph.index, size: size, isRevealed: paragraph.revealed,
                                             canReveal: paragraph.canReveal, wrapped: paragraph.wrapsQuote,
                                             fadeOrigin: fadeOrigin, layered: layerBlocks)
            if usesIDs {
                fold.blockID = paragraph.identifier(occurrences: &occurrences)
            }
            fold.thinking = thinking
            fold.ink = paragraph.ink
            guard let text = text(position, fold) else { return nil }
            blocks.append((text, fold, y))
            y += size.height
        }
        return blocks
    }

    public func selectedRange(_ selection: (Text) -> NSRange?) -> NSRange? {
        var selected: NSRange?
        for block in blocks {
            guard let current = selection(block.text) else { continue }
            let range = blockRanges[block.fold.index]
            guard let local = current.intersection(NSRange(location: 0, length: range.length)), local.length > 0 else { continue }
            let global = NSRange(location: range.location + local.location, length: local.length)
            selected = selected.map { NSUnionRange($0, global) } ?? global
        }
        return selected
    }
}

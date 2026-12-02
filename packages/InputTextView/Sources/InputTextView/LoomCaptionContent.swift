import AppKit
import CoreText
import LoomUI
import TGUIKit

public struct LoomCaptionContent {
    public struct Link {
        public let range: NSRange
        public let value: Any
        public let title: String
    }

    public struct Marker {
        public let range: NSRange
        public let value: Any
    }

    public let original: NSAttributedString
    public let displayed: NSAttributedString
    public let shaped: NSAttributedString
    public let marks: [Marker]
    public let links: [Link]
    public let hitLinks: [(range: NSRange, target: String)]
    public let blocks: [TextSystem.AttributedParagraphBlock]
    public let blockData: [TextViewBlockQuoteData]
    public let spoilers: [NSRange]

    public init(_ text: NSAttributedString) {
        original = NSAttributedString(attributedString: text)
        let displayed = NSMutableAttributedString(attributedString: text)
        let range = NSRange(location: 0, length: text.length)
        var marks: [Marker] = []
        text.enumerateAttribute(TextInputAttributes.embedded, in: range) { value, itemRange, _ in
            guard let value = value as? AnyHashable else { return }
            marks.append(Marker(range: itemRange, value: value.base))
            displayed.addAttribute(.foregroundColor, value: NSColor.clear, range: itemRange)
        }
        self.marks = marks
        self.displayed = NSAttributedString(attributedString: displayed)

        let shaped = NSMutableAttributedString(attributedString: displayed)
        shaped.removeAttribute(.strikethroughStyle, range: range)
        var blockData: [TextViewBlockQuoteData] = []
        var blocks: [TextSystem.AttributedParagraphBlock] = []
        text.enumerateAttribute(TextInputAttributes.quote, in: range) { value, itemRange, _ in
            guard let value = value as? TextViewBlockQuoteData else { return }
            blockData.append(value)
            let header = value.header.map { CGSize(width: $0.0.size.width, height: 20) } ?? .zero
            blocks.append(.init(range: itemRange, padding: value.space, trailingInset: 20, headerSize: header))
        }
        self.blockData = blockData
        self.blocks = blocks
        var spoilers: [NSRange] = []
        text.enumerateAttribute(TextInputAttributes.spoiler, in: range) { value, itemRange, _ in
            if value != nil { spoilers.append(itemRange) }
        }
        self.spoilers = spoilers
        var links: [Link] = []
        var hitLinks: [(range: NSRange, target: String)] = []
        text.enumerateAttribute(.link, in: range) { value, itemRange, _ in
            guard let value else { return }
            let identifier = String(links.count)
            let title = TGUIKitAccessibility.trimmingTrailingChevron((text.string as NSString).substring(with: itemRange))
            links.append(Link(range: itemRange, value: value, title: title))
            shaped.addAttribute(.link, value: identifier, range: itemRange)
            text.enumerateAttributes(in: itemRange) { _, hitRange, _ in hitLinks.append((hitRange, identifier)) }
        }
        self.links = links
        self.hitLinks = hitLinks
        let tokenKeys: [NSAttributedString.Key] = [.cursor, TextInputAttributes.quote, TextInputAttributes.formattedDate,
            TextInputAttributes.embedded, TextInputAttributes.customEmoji, TextInputAttributes.textMention, TextInputAttributes.textUrl]
        for key in tokenKeys {
            var index = 0
            text.enumerateAttribute(key, in: range) { value, itemRange, _ in
                guard value != nil else { return }
                shaped.addAttribute(key, value: String(index), range: itemRange)
                index += 1
            }
        }
        self.shaped = NSAttributedString(attributedString: shaped)
    }

    public func measure(width: CGFloat, lineLimit: Int?, reserve: CGFloat = 0) -> TextSystem.AttributedParagraphShape {
        TextSystem.shapeAttributedParagraph(shaped, width: width, lineLimit: lineLimit, truncationReserve: reserve, blocks: blocks)
    }

    public func codeText(from firstLine: NSRange) -> String {
        var end = NSMaxRange(firstLine)
        while end < original.length {
            var range = NSRange()
            guard original.attribute(TextInputAttributes.quote, at: end, longestEffectiveRange: &range, in: NSRange(location: end, length: original.length - end)) != nil else { break }
            end = NSMaxRange(range)
        }
        return (original.string as NSString).substring(with: NSRange(location: firstLine.location, length: end - firstLine.location))
    }
}

import Cocoa
import CoreText
import LoomUI
import TGUIKit

enum ChatLoomDrawnNewsBody {
    struct Prepared {
        let text: LoomHostTextLayout
        let links: [String: ChatLoomTextBubble.Link]
    }

    static let linkPrefix = "news"

    static func prepare(_ layout: TextViewLayout) -> Prepared? {
        guard let families = ChatLoomTextBubble.textFamilies(layout) else { return nil }
        var ranges: [(range: NSRange, target: String)] = []
        var links: [String: ChatLoomTextBubble.Link] = [:]
        if families.contains(.links) {
            let table = ChatLoomTextBubble.links(layout, prefix: linkPrefix)
            ranges = table.ranges
            links = table.values
        }
        guard let text = ChatLoomTextBubble.hostLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: 0,
                                                       families: families, links: ranges) else { return nil }
        return Prepared(text: text.withFixedColors(), links: links)
    }

    static func host(_ text: NSAttributedString, width: CGFloat, interactions: TextViewInteractions, strokeLinks: Bool) -> LoomHostTextLayout? {
        let decorations: ChatCompactTextLayout.Decorations? = ChatCompactTextItem.plain(text) ? nil
            : .init(strokeLinks: strokeLinks, isDomainLink: interactions.isDomainLink, vouchedKeys: ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities]), highlight: nil)
        return ChatCompactTextLayout.body(text, maxWidth: width, decorations: decorations)
    }

    static func prepare(_ host: LoomHostTextLayout, string: NSAttributedString, interactions: TextViewInteractions, mayItems: Bool) -> Prepared? {
        let selectable = ChatHostSelectableText(host: host, string: string, interactions: interactions, mayItems: mayItems, alwaysStaticItems: true)
        let table = ChatLoomTextBubble.links(selectable, prefix: linkPrefix)
        guard let text = selectable.hostLayout(paletteIdentity: 0, links: table.ranges) else { return nil }
        return Prepared(text: text.withFixedColors(), links: table.values)
    }

    static func lineBottoms(_ host: LoomHostTextLayout, textOnly: Bool) -> [CGFloat] {
        var result: [CGFloat] = []
        for (line, origin) in zip(host.lines, host.origins) {
            if textOnly, !hasText(line, in: host.string) { continue }
            var descent: CGFloat = 0
            CTLineGetTypographicBounds(line, nil, &descent, nil)
            let bottom = ceil(origin.y + descent)
            if bottom <= host.size.height + 1 {
                result.append(bottom)
            }
        }
        return result
    }

    static func textLineEnd(_ host: LoomHostTextLayout, index: Int) -> CGPoint? {
        let lines = zip(host.lines, host.origins).filter { hasText($0.0, in: host.string) }
        guard lines.indices.contains(index) else { return nil }
        let (line, origin) = lines[index]
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
        return CGPoint(x: origin.x + max(0, width), y: origin.y)
    }

    private static func hasText(_ line: CTLine, in string: NSString) -> Bool {
        let range = CTLineGetStringRange(line)
        guard range.location >= 0, range.length >= 0, range.location + range.length <= string.length else { return false }
        return !string.substring(with: NSRange(location: range.location, length: range.length)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    struct LinkTarget {
        let value: Any
        let interactions: TextViewInteractions
    }

    static func targets(_ links: [String: ChatLoomTextBubble.Link]) -> [String: LinkTarget] {
        links.mapValues { LinkTarget(value: $0.value, interactions: $0.layout.interactions) }
    }

    static func open(_ target: String, in links: [String: LinkTarget]) -> Bool {
        guard let link = links[target] else { return false }
        link.interactions.processURL(link.value)
        return true
    }
}

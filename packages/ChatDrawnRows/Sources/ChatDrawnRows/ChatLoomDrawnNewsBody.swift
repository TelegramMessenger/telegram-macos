import Foundation
import CoreText
import LoomUI
import InputView
import ChatModeTypes

public enum ChatLoomDrawnNewsBody {
    public struct Prepared {
        public let text: LoomHostTextLayout
        public let links: [String: ChatLoomTextBubble.Link]
    }

    public static let linkPrefix = "news"

    public static func prepare(_ layout: ChatDrawnSelectableText) -> Prepared? {
        guard let families = ChatLoomTextBubble.textFamilies(layout) else { return nil }
        var links: [String: ChatLoomTextBubble.Link] = [:]
        let body = ChatLoomTextBubble.Text(layout, drawingSize: layout.layoutSize, origin: .zero)
        guard let text = ChatLoomTextBubble.hostLayout(for: body, id: linkPrefix, palette: 0, families: families,
                                                       links: &links) else { return nil }
        return Prepared(text: text.withFixedColors(), links: links)
    }

    public static func host(_ spans: ChatTextSpans, width: CGFloat, interactions: TextViewInteractions, strokeLinks: Bool) -> (host: LoomHostTextLayout, spans: ChatTextSpans)? {
        guard let layout = spans.layout(width: width) else { return nil }
        let strokes = strokeLinks && !spans.links.isEmpty
        return (spans.decorated(layout.host, strokesLink: strokes ? { interactions.isDomainLink($0, $1) } : nil), spans)
    }

    public static func prepare(_ host: LoomHostTextLayout, value: ChatTextValue, interactions: TextViewInteractions, mayItems: Bool) -> Prepared? {
        let selectable = ChatHostSelectableText(host: host, value: value, interactions: interactions, mayItems: mayItems, alwaysStaticItems: true)
        let table = ChatLoomTextBubble.links(selectable, prefix: linkPrefix)
        guard let text = selectable.hostLayout(paletteIdentity: 0, links: table.ranges) else { return nil }
        return Prepared(text: text.withFixedColors(), links: table.values)
    }

    public static func lineBottoms(_ host: LoomHostTextLayout, textOnly: Bool) -> [CGFloat] {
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

    public static func textLineEnd(_ host: LoomHostTextLayout, index: Int) -> CGPoint? {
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

    public struct LinkTarget {
        public let value: Any
        public let interactions: TextViewInteractions
    }

    public static func targets(_ links: [String: ChatLoomTextBubble.Link]) -> [String: LinkTarget] {
        links.mapValues { LinkTarget(value: $0.value, interactions: $0.layout.interactions) }
    }

    public static func open(_ target: String, in links: [String: LinkTarget]) -> Bool {
        guard let link = links[target] else { return false }
        link.interactions.processURL(link.value)
        return true
    }
}

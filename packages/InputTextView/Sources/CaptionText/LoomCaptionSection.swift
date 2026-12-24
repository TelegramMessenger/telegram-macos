import Foundation
import LoomCore
import LoomUI

open class LoomCaptionSection {
    public let content: LoomCaptionContent
    public let presentation = LoomCaptionSurface.Presentation()
    public let allowsDisclosure: Bool
    public private(set) var menuSelection: NSRange?
    public private(set) var shape: TextSystem.AttributedParagraphShape
    public private(set) var canDisclose = false
    public private(set) var collapsed = false
    public private(set) var size: CGSize = .zero
    private let font: LoomFont
    private var disclosed = false

    public init(_ content: LoomCaptionContent, font: LoomFont) {
        self.content = content
        self.font = font
        allowsDisclosure = content.blockData.last?.collapsable == true
        shape = TextSystem.shapeAttributedParagraph(content.shaped, width: 0, blocks: content.blocks, defaultFont: font)
    }

    public func measure(width: CGFloat) {
        shape = TextSystem.shapeAttributedParagraph(content.shaped, width: width, blocks: content.blocks, defaultFont: font)
        canDisclose = allowsDisclosure && !shape.blocks.isEmpty && shape.lines.count > 3
        collapsed = canDisclose && !disclosed
        size = shape.size
        if collapsed {
            size.height = shape.lines[1].frame.maxY + 8
        }
    }

    public func inheritMenuSelection(from previous: LoomCaptionSection) {
        if menuSelection == nil, previous.content.text == content.text {
            menuSelection = previous.menuSelection
        }
    }

    public func selectForMenu(_ proposed: NSRange?) -> NSRange? {
        let length = (content.text as NSString).length
        if menuSelection == nil, let proposed, proposed.length > 0,
           proposed.location >= 0, proposed.location < length {
            var range = proposed
            let onLink = content.links.contains { NSLocationInRange(proposed.location, $0.range) }
            if !onLink, let quote = content.quotes.first(where: { NSLocationInRange(proposed.location, $0) }) {
                let run = content.runs.first { NSLocationInRange(proposed.location, $0.range) }?.range.length ?? 0
                range = NSRange(location: max(0, quote.location), length: min(length, run + quote.length))
            }
            menuSelection = range
        }
        guard let menuSelection, menuSelection.length <= length - menuSelection.location else { return nil }
        return menuSelection
    }

    public func toggle(width: CGFloat) {
        disclosed.toggle()
        measure(width: width)
    }
}

public struct LoomCaptionSectionLayout {
    public let text: LoomHostTextLayout?
    public let headers: [(rect: CGRect, firstLine: NSRange)]
    public let dates: [String: TextViewFormattedDateData]
    public let links: [String: LoomCaptionContent.Link]
    public let emojis: [(id: String, value: Any)]

    public static func linkTarget(serial: Int, _ target: String) -> String {
        "s\(serial).\(target)"
    }

    public static func dateTarget(serial: Int, _ index: Int) -> String {
        "d\(serial).\(index)"
    }

    public init(_ section: LoomCaptionSection, surface: LoomCaptionSurface, serial: Int, tint: LoomColor, spoilerColor: LoomColor, ruler: LoomCaptionRuler,
                snap: (CGRect) -> CGRect, isEmoji: (Any) -> Bool, onReveal: @escaping () -> Void) {
        let content = section.content
        let shape = section.shape
        headers = section.canDisclose ? [] : surface.codeHeaders

        var links: [String: LoomCaptionContent.Link] = [:]
        for (index, link) in content.links.enumerated() {
            links[Self.linkTarget(serial: serial, String(index))] = link
        }
        self.links = links
        var hits = content.hitLinks.map { (range: $0.range, target: Self.linkTarget(serial: serial, $0.target)) }
        var dates: [String: TextViewFormattedDateData] = [:]
        for (range, date) in content.formattedDates {
            let target = Self.dateTarget(serial: serial, dates.count)
            dates[target] = date
            hits.append((range, target))
        }
        self.dates = dates

        guard let hosted = surface.hosted, content.shaped.length > 0 else {
            text = nil
            emojis = []
            return
        }
        var placed: [(range: NSRange, id: String, rect: CGRect)] = []
        var emojis: [(id: String, value: Any)] = []
        if !content.marks.isEmpty {
            let layout = shape.blocks.isEmpty ? hosted : Self.markerLayout(content: content, shape: shape, ruler: ruler)
            for mark in content.marks {
                guard isEmoji(mark.value), let rect = layout?.embeddedRect(for: mark.range).map(snap), rect.width > 10 else { continue }
                let id = "galleryCaption.emoji.\(serial).\(placed.count)"
                emojis.append((id, mark.value))
                placed.append((mark.range, id, rect))
            }
        }
        self.emojis = emojis

        let spoilers: [(range: NSRange, rect: CGRect)]
        if section.presentation.spoilersVisible {
            spoilers = []
        } else {
            let ranges = shape.lines.flatMap { line in content.spoilers.compactMap { $0.intersection(line.range) } }
            spoilers = Array(zip(ranges, surface.spoilerRects)).map { (range: $0.0, rect: $0.1) }
        }

        text = LoomHostTextLayout(lines: hosted.lines, origins: hosted.origins, size: hosted.size, lineHeight: hosted.lineHeight,
                                  string: content.shaped.string, paletteIdentity: 0, supported: true, links: hits, fills: hosted.fills,
                                  spoilers: spoilers, spoilerColor: spoilerColor, emojis: placed, decoration: hosted.decoration,
                                  inlineMediaTint: tint, onSpoilerReveal: onReveal)
    }

    private static func markerLayout(content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape, ruler: LoomCaptionRuler) -> LoomHostTextLayout? {
        let origins = shape.lines.map { line in
            CGPoint(x: ruler.pen(line.line, line.flush, shape.size.width) + line.frame.minX, y: line.frame.minY)
        }
        return LoomHostTextLayout(lines: shape.lines.map(\.line), origins: origins, size: shape.size, lineHeight: shape.lineHeight,
                                  string: content.shaped.string, paletteIdentity: 0, supported: true)
    }
}

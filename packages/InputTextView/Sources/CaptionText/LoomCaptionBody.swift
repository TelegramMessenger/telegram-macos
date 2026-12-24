import Foundation
import LoomCore
import LoomUI

public struct LoomCaptionBody {
    public struct Style {
        let font: LoomFont
        let color: LoomColor
        let spoilerColor: LoomColor

        public init(font: LoomFont, color: LoomColor, spoilerColor: LoomColor) {
            self.font = font
            self.color = color
            self.spoilerColor = spoilerColor
        }
    }

    public struct Emoji {
        let range: NSRange
        let identify: (_ index: Int, _ color: LoomColor?) -> String?

        public init(range: NSRange, identify: @escaping (_ index: Int, _ color: LoomColor?) -> String?) {
            self.range = range
            self.identify = identify
        }
    }

    public static let rasterOutset = CGSize(width: 2, height: 3)

    public let layout: LoomHostTextLayout

    public init?(content: LoomCaptionContent, width: CGFloat, cutout: CGSize?, style: Style, ruler: LoomCaptionRuler, emojis inline: [Emoji] = [],
                 chrome: (_ blocks: [(frame: CGRect, data: TextViewBlockQuoteData)], _ size: CGSize) -> ((LoomDrawingContext) -> Void)?) {
        let blockInputs = zip(content.quotes, content.blockData).map { range, data in
            let headerSize = data.header.map { header in
                CGSize(width: header.label.layout(width: .greatestFiniteMagnitude, lineLimit: 1)?.size.width ?? header.size.width, height: 20)
            } ?? .zero
            return TextSystem.AttributedParagraphBlock(range: range, padding: data.space, trailingInset: 20, headerSize: headerSize)
        }
        let shape = TextSystem.shapeAttributedParagraph(content.shaped, width: width, blocks: blockInputs, defaultFont: style.font, topLeadingCutout: cutout)
        let blocks = shape.blocks.map { (frame: $0.frame, data: content.blockData[$0.index]) }
        let placements = shape.lines.map { line in
            let penOffset = ruler.pen(line.line, line.flush, shape.size.width)
            let rtlInset: CGFloat = line.flush == 1 && blocks.contains(where: { $0.frame.contains(line.frame.origin) }) ? 28 : 0
            let origin = CGPoint(x: line.frame.minX + penOffset - rtlInset, y: line.frame.minY)
            return (origin: origin, attachmentOffset: rtlInset)
        }
        let origins = placements.map(\.origin)
        let lineFills = content.runs.contains { $0.strikethrough || $0.underline } ? Self.ruleFills(content, shape: shape, origins: origins, style: style, ruler: ruler) : []
        let spoilerRects = content.spoilers.isEmpty ? [] : Self.spoilerRects(content.spoilers, shape: shape, ruler: ruler)
        let spoilerColor = spoilerRects.isEmpty ? nil : style.spoilerColor
        let rasterBounds = CGRect(origin: .zero, size: shape.size).insetBy(dx: -Self.rasterOutset.width, dy: -Self.rasterOutset.height)
        let spoilerMask = spoilerRects.isEmpty ? nil : CGRect(origin: .zero, size: rasterBounds.size)
        let decoration = Self.decoration(for: blocks, chrome: chrome(blocks, shape.size), clip: spoilerMask == nil ? nil : rasterBounds)
        let shapedLines = shape.lines.map(\.line)
        func makeLayout(emojis: [(range: NSRange, id: String, rect: CGRect)]) -> LoomHostTextLayout? {
            LoomHostTextLayout(lines: shapedLines, origins: origins, size: shape.size,
                               lineHeight: shape.lineHeight, string: content.shaped.string, paletteIdentity: 0, supported: true,
                               spoilers: spoilerRects, spoilerColor: spoilerColor,
                               emojis: emojis,
                               decoration: decoration, lineFills: lineFills, spoilerMaskBounds: spoilerMask)
        }
        guard var layout = makeLayout(emojis: []) else {
            let source = content.text as NSString
            let plain = LoomCoreTextBackend.Label(spans: content.runs.map { run in
                LoomCoreTextBackend.Label.Span(source.substring(with: run.range), font: run.font ?? style.font, color: run.ink ?? style.color)
            })
            guard let fallback = plain.layout(width: max(1, width), alignment: .natural) else { return nil }
            self.layout = fallback
            return
        }
        var emojis: [(range: NSRange, id: String, rect: CGRect)] = []
        var index = 0
        for emoji in inline {
            guard let rect = layout.embeddedRect(for: emoji.range), rect.width > 10,
                  let line = shape.lines.firstIndex(where: { NSIntersectionRange($0.range, emoji.range) == emoji.range }) else { continue }
            if let id = emoji.identify(index, content.runs.last?.ink) {
                emojis.append((emoji.range, id, rect.offsetBy(dx: placements[line].attachmentOffset, dy: 0)))
            }
            index += 1
        }
        if !emojis.isEmpty, let resolved = makeLayout(emojis: emojis) {
            layout = resolved
        }
        self.layout = layout
    }

    private static func decoration(for blocks: [(frame: CGRect, data: TextViewBlockQuoteData)], chrome: ((LoomDrawingContext) -> Void)?, clip: CGRect?) -> LoomHostTextDecoration? {
        guard !blocks.isEmpty || clip != nil else { return nil }
        let bounds = blocks.reduce(CGRect.null) { $0.union($1.frame) }
        return LoomHostTextDecoration(bounds: bounds.isNull ? .zero : bounds, drawsLiveWithConcealedSpoilers: !blocks.isEmpty) { context, pass, draw in
            context.saveGState()
            if pass == .full { chrome?(context) }
            if let clip {
                context.clip(to: clip)
            }
            draw()
            context.restoreGState()
        }
    }

    private static func spoilerRects(_ ranges: [NSRange], shape: TextSystem.AttributedParagraphShape, ruler: LoomCaptionRuler) -> [(range: NSRange, rect: CGRect)] {
        shape.lines.flatMap { line in
            let x = line.frame.minX + (line.flush == 1 ? shape.size.width - line.frame.width : 0)
            let y = line.frame.minY - line.frame.height + 2
            let height = line.frame.height + ceil(ruler.tail(line.line))
            return ranges.compactMap { span -> (range: NSRange, rect: CGRect)? in
                let range = NSIntersectionRange(span, line.range)
                guard range.length > 0 else { return nil }
                let start = ruler.offset(line.line, range.location)
                let end = ruler.offset(line.line, NSMaxRange(range))
                return (range, CGRect(x: x + min(start, end), y: y, width: abs(end - start), height: height))
            }
        }
    }

    private static func ruleFills(_ content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape, origins: [CGPoint],
                                  style: Style, ruler: LoomCaptionRuler) -> [[(rect: CGRect, color: LoomColor)]] {
        let paragraphFont = content.runs.first?.font ?? style.font
        return zip(shape.lines, origins).map { line, origin -> [(rect: CGRect, color: LoomColor)] in
            var strikes: [(rect: CGRect, color: LoomColor)] = []
            var underlines: [(rect: CGRect, color: LoomColor)] = []
            for run in content.runs where (run.strikethrough || run.underline) && !run.customEmoji {
                let range = NSIntersectionRange(run.range, line.range)
                guard range.length > 0 else { continue }
                let start = floor(ruler.offset(line.line, range.location))
                let end = ceil(ruler.offset(line.line, NSMaxRange(range)))
                let x = origin.x + min(start, end)
                let width = abs(end - start)
                let color = run.ink ?? style.color
                if run.strikethrough {
                    let font = run.font ?? paragraphFont
                    let y = origin.y - font.capHeight / 2
                    strikes.append((CGRect(x: x, y: y, width: width, height: 1), color))
                }
                if run.underline {
                    underlines.append((CGRect(x: x, y: origin.y + 1, width: width, height: 1), color))
                }
            }
            return strikes + underlines
        }
    }
}

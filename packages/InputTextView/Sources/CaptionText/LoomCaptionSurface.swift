import Foundation
import LoomCore
import LoomUI

public struct LoomCaptionSurface {
    public final class Presentation {
        public var hasSelection: () -> Bool = { false }
        public var spoilersVisible = false
        public var isRevealingSpoilers = false

        public init() {}
    }

    public let spoilerRects: [CGRect]
    public let codeHeaders: [(rect: CGRect, firstLine: NSRange)]
    public let hosted: LoomHostTextLayout?

    public typealias Draw = (LoomDrawingContext, LoomHostTextDecoration.Pass, () -> Void) -> Void

    public init(content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape, includesLinks: Bool, ruler: LoomCaptionRuler,
                plain: () -> (font: LoomFont, color: LoomColor),
                draw: (_ blocks: [(frame: CGRect, data: TextViewBlockQuoteData)], _ spoilers: [CGRect]) -> Draw) {
        let lines = shape.lines.map(\.line)
        let linePens = shape.lines.map { ruler.pen($0.line, $0.flush, shape.size.width) }
        let positioned = zip(shape.lines, linePens).map { line, pen in
            CGPoint(x: pen + line.frame.minX, y: line.frame.minY)
        }
        let origins = zip(shape.lines, positioned).map { line, origin in
            let indentation: CGFloat = line.flush == 1 && shape.blocks.contains(where: { $0.frame.contains(line.frame.origin) }) ? 28 : 0
            return CGPoint(x: origin.x - indentation, y: origin.y)
        }
        let spoilerRects = Self.spoilerFrames(shape, ranges: content.spoilers, ruler: ruler)
        self.spoilerRects = spoilerRects
        let blocks = shape.blocks.map { (frame: $0.frame, data: content.blockData[$0.index]) }
        codeHeaders = shape.blocks.compactMap { block in
            guard content.blockData[block.index].header != nil else { return nil }
            return (CGRect(x: block.frame.minX, y: block.frame.minY, width: block.frame.width, height: 22), block.firstLine)
        }
        let selectionGeometry: LoomHostTextDecoration.SelectionGeometry? = content.blocks.isEmpty ? nil : .init(
            paintX: { index, origin in
                let line = shape.lines[index]
                let x = origin.x - origins[index].x + linePens[index]
                let inside = blocks.contains { $0.0.contains(CGPoint(x: x, y: origin.y)) }
                return inside ? x + (line.flush == 1 ? -20 : 8) : x
            },
            dragX: { positioned[$0].x },
            constrainsLeadingEdge: { shape.lines[$0].flush == 1 }
        )
        let decoration: LoomHostTextDecoration? = selectionGeometry == nil && spoilerRects.isEmpty ? nil : .init(
            bounds: CGRect(origin: .zero, size: shape.size), selectionGeometry: selectionGeometry, draw: draw(blocks, spoilerRects)
        )
        hosted = LoomHostTextLayout(lines: lines, origins: origins, size: shape.size, lineHeight: shape.lineHeight,
                                    string: content.shaped.string, paletteIdentity: 0, supported: true, links: includesLinks ? content.hitLinks : [],
                                    fills: Self.fills(for: content.runs, lines: shape.lines, positions: origins, ruler: ruler, plain: plain), decoration: decoration)
    }

    private static func spoilerFrames(_ shape: TextSystem.AttributedParagraphShape, ranges: [NSRange], ruler: LoomCaptionRuler) -> [CGRect] {
        guard !ranges.isEmpty else { return [] }
        return shape.lines.flatMap { line -> [CGRect] in
            let rectY = line.frame.minY - line.frame.height + 2
            let rectHeight = line.frame.height + ceil(ruler.tail(line.line))
            let flushOffset = line.flush == 1 ? shape.size.width - line.frame.width : 0
            return ranges.compactMap { range -> CGRect? in
                guard let kept = range.intersection(line.range) else { return nil }
                let a = ruler.offset(line.line, kept.location)
                let b = ruler.offset(line.line, NSMaxRange(kept))
                return CGRect(x: min(a,b) + line.frame.minX + flushOffset, y: rectY, width: abs(b-a), height: rectHeight)
            }
        }
    }

    private static func fills(for runs: [LoomCaptionContent.Run], lines: [TextSystem.AttributedParagraphShape.Line], positions: [CGPoint], ruler: LoomCaptionRuler,
                              plain: () -> (font: LoomFont, color: LoomColor)) -> [(rect: CGRect, color: LoomColor)] {
        var result: [(rect: CGRect, color: LoomColor)] = []
        for (line, position) in zip(lines, positions) {
            for run in runs where (run.strikethrough && !run.embedded) || run.underline {
                guard let range = run.range.intersection(line.range), range.length > 0 else { continue }
                if !line.isLastAllowedLine && run.customEmoji { continue }
                let start = floor(ruler.offset(line.line, range.location))
                var end = ceil(ruler.offset(line.line, min(NSMaxRange(range), NSMaxRange(line.range))))
                if line.isLastAllowedLine {
                    let visibleStart = ruler.index(line.line, CGPoint(x: start, y: line.frame.minY))
                    if start > 0 && end == 0 { end = line.frame.width }
                    if start == 0 && !NSLocationInRange(visibleStart, range) { continue }
                }
                let color = run.embedded ? LoomColor(red: 0, green: 0, blue: 0, alpha: 0) : run.ink ?? plain().color
                let x = min(start, end) + position.x
                let width = abs(end - start)
                if run.strikethrough && !run.embedded {
                    let font = run.font ?? plain().font
                    result.append((CGRect(x: x, y: position.y - font.capHeight / 2, width: width, height: 1), color))
                }
                if run.underline { result.append((CGRect(x: x, y: position.y + 1, width: width, height: 1), color)) }
            }
        }
        return result
    }
}

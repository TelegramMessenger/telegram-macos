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

    public let spoilers: [(range: NSRange, rect: CGRect)]
    public let codeHeaders: [(rect: CGRect, firstLine: NSRange)]
    public let hosted: LoomHostTextLayout?

    public typealias Draw = (LoomDrawingContext, LoomHostTextDecoration.Pass, () -> Void) -> Void

    public init(content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape, includesLinks: Bool, ruler: LoomCaptionRuler,
                plain: () -> (font: LoomFont, color: LoomColor),
                draw: (_ blocks: [(frame: CGRect, data: TextViewBlockQuoteData)], _ spoilers: [CGRect]) -> Draw) {
        let lines = shape.lines.map(\.line)
        let origins = shape.lines.map { line in
            let indentation: CGFloat = line.flush == 1 && shape.blocks.contains(where: { $0.frame.contains(line.frame.origin) }) ? 28 : 0
            return CGPoint(x: ruler.pen(line.line, line.flush, shape.size.width) + line.frame.minX - indentation, y: line.frame.minY)
        }
        let spoilers = shape.covers(content.spoilers)
        self.spoilers = spoilers
        let blocks = shape.blocks.map { (frame: $0.frame, data: content.blockData[$0.index]) }
        codeHeaders = shape.blocks.compactMap { block in
            guard content.blockData[block.index].header != nil else { return nil }
            return (CGRect(x: block.frame.minX, y: block.frame.minY, width: block.frame.width, height: 22), block.firstLine)
        }
        let decoration: LoomHostTextDecoration? = content.blocks.isEmpty && spoilers.isEmpty ? nil : .init(
            bounds: CGRect(origin: .zero, size: shape.size), draw: draw(blocks, spoilers.map(\.rect))
        )
        hosted = LoomHostTextLayout(lines: lines, origins: origins, size: shape.size, lineHeight: shape.lineHeight,
                                    string: content.shaped.string, paletteIdentity: 0, supported: true, links: includesLinks ? content.hitLinks : [],
                                    fills: Self.fills(for: content.runs, lines: shape.lines, positions: origins, ruler: ruler, plain: plain), decoration: decoration)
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

import AppKit
import CoreText
import LoomUI
import LoomAppKit; import TelegramTheme; import Colors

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

    public init(content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape, presentation: Presentation,
                revealOnly: Bool = false, drawsBlockChrome: Bool = true, spoilerCanvasSize: CGSize? = nil) {
        self.init(content: content, shape: shape, presentation: presentation, revealOnly: revealOnly,
                  drawsBlockChrome: drawsBlockChrome, spoilerCanvasSize: spoilerCanvasSize, usesNativeBlockArtwork: false, includesLinks: true)
    }

    public init(content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape, presentation: Presentation,
                revealOnly: Bool = false, drawsBlockChrome: Bool = true, spoilerCanvasSize: CGSize? = nil,
                usesNativeBlockArtwork _: Bool, includesLinks: Bool) {
        let lines = shape.lines.map(\.line)
        let linePens = shape.lines.map { CGFloat(CTLineGetPenOffsetForFlush($0.line, $0.flush, shape.size.width)) }
        let positioned = zip(shape.lines, linePens).map { line, pen in
            CGPoint(x: pen + line.frame.minX, y: line.frame.minY)
        }
        let origins = zip(shape.lines, positioned).map { line, origin in
            let indentation: CGFloat = line.flush == 1 && shape.blocks.contains(where: { $0.frame.contains(line.frame.origin) }) ? 28 : 0
            return CGPoint(x: origin.x - indentation, y: origin.y)
        }
        let spoilerRects = Self.spoilerFrames(shape, ranges: content.spoilers)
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
        let chrome = revealOnly || !drawsBlockChrome ? nil : CaptionBlocksInk(blocks: blocks, size: shape.size)
        let decoration: LoomHostTextDecoration? = selectionGeometry == nil && spoilerRects.isEmpty ? nil : .init(
            bounds: CGRect(origin: .zero, size: shape.size), selectionGeometry: selectionGeometry
        ) { ctx, pass, glyphs in
            if pass == .full, let chrome {
                chrome.ink.draw(in: ctx, dirtyRect: ctx.boundingBoxOfClipPath, flipped: true)
            }
            ctx.saveGState()
            if revealOnly {
                ctx.clip(to: spoilerRects)
            } else if !spoilerRects.isEmpty && (!presentation.spoilersVisible || presentation.isRevealingSpoilers) {
                ctx.addRects(spoilerRects)
                ctx.addRect(CGRect(origin: .zero, size: spoilerCanvasSize ?? shape.size))
                ctx.clip(using: .evenOdd)
            }
            glyphs()
            ctx.restoreGState()
        }
        hosted = LoomHostTextLayout(lines: lines, origins: origins, size: shape.size, lineHeight: shape.lineHeight,
                                    string: content.shaped.string, paletteIdentity: 0, supported: true, links: includesLinks ? content.hitLinks : [],
                                    fills: Self.fills(for: content.runs, lines: shape.lines, positions: origins), decoration: decoration)
    }

    private static func spoilerFrames(_ shape: TextSystem.AttributedParagraphShape, ranges: [NSRange]) -> [CGRect] {
        guard !ranges.isEmpty else { return [] }
        return shape.lines.flatMap { line -> [CGRect] in
            var descent: CGFloat = 0, leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line.line, nil, &descent, &leading)
            let rectY = line.frame.minY - line.frame.height + 2
            let rectHeight = line.frame.height + ceil(descent - leading)
            let flushOffset = line.flush == 1 ? shape.size.width - line.frame.width : 0
            return ranges.compactMap { range -> CGRect? in
                guard let kept = range.intersection(line.range) else { return nil }
                let a = CTLineGetOffsetForStringIndex(line.line, kept.location, nil)
                let b = CTLineGetOffsetForStringIndex(line.line, NSMaxRange(kept), nil)
                return CGRect(x: min(a,b) + line.frame.minX + flushOffset, y: rectY, width: abs(b-a), height: rectHeight)
            }
        }
    }

    private static func fills(for runs: [LoomCaptionContent.Run], lines: [TextSystem.AttributedParagraphShape.Line], positions: [CGPoint]) -> [(rect: CGRect, color: CGColor)] {
        var result: [(rect: CGRect, color: CGColor)] = []
        for (line, position) in zip(lines, positions) {
            for run in runs where (run.strikethrough && !run.embedded) || run.underline {
                guard let range = run.range.intersection(line.range), range.length > 0 else { continue }
                if !line.isLastAllowedLine && run.customEmoji { continue }
                let start = floor(CTLineGetOffsetForStringIndex(line.line, range.location, nil))
                var end = ceil(CTLineGetOffsetForStringIndex(line.line, min(NSMaxRange(range), NSMaxRange(line.range)), nil))
                if line.isLastAllowedLine {
                    let visibleStart = CTLineGetStringIndexForPosition(line.line, CGPoint(x: start, y: line.frame.minY))
                    if start > 0 && end == 0 { end = line.frame.width }
                    if start == 0 && !NSLocationInRange(visibleStart, range) { continue }
                }
                let color = (run.embedded ? NSColor.clear : run.color ?? presentation.colors.text).cgColor
                let x = min(start, end) + position.x
                let width = abs(end - start)
                if run.strikethrough && !run.embedded {
                    let font = run.font ?? .normal(.text)
                    result.append((CGRect(x: x, y: position.y - CTFontGetCapHeight(font) / 2, width: width, height: .borderSize), color))
                }
                if run.underline { result.append((CGRect(x: x, y: position.y + 1, width: width, height: .borderSize), color)) }
            }
        }
        return result
    }
}

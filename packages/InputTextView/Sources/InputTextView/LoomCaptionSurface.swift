import AppKit
import CoreText
import LoomUI
import TGUIKit

public struct LoomCaptionSurface {
    public struct Marker {
        public let rect: CGRect
        public let value: Any
    }

    public final class Presentation {
        public var hasSelection: () -> Bool = { false }
        public var spoilersVisible = false
        public var isRevealingSpoilers = false

        public init() {}
    }

    public let shape: TextSystem.AttributedParagraphShape
    public let origins: [CGPoint]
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
                usesNativeBlockArtwork: Bool, includesLinks: Bool) {
        self.shape = shape
        let lines = shape.lines.map(\.line)
        let linePens = shape.lines.map { CGFloat(CTLineGetPenOffsetForFlush($0.line, $0.flush, shape.size.width)) }
        let positioned = zip(shape.lines, linePens).map { line, pen in
            CGPoint(x: pen + line.frame.minX, y: line.frame.minY)
        }
        let origins = zip(shape.lines, positioned).map { line, origin in
            let indentation: CGFloat = line.flush == 1 && shape.blocks.contains(where: { $0.frame.contains(line.frame.origin) }) ? 28 : 0
            return CGPoint(x: origin.x - indentation, y: origin.y)
        }
        self.origins = origins
        let spoilerRects = Self.spoilerFrames(shape, ranges: content.spoilers)
        self.spoilerRects = spoilerRects
        let blocks = shape.blocks.map { ($0.frame, content.blockData[$0.index]) }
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
            bounds: CGRect(origin: .zero, size: shape.size), selectionGeometry: selectionGeometry
        ) { ctx, pass, glyphs in
            if pass == .full && !revealOnly && drawsBlockChrome {
                for (frame, block) in blocks {
                    Self.drawBlock(frame, data: block, selected: presentation.hasSelection(), usesNativeArtwork: usesNativeBlockArtwork, in: ctx)
                }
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
                                    string: content.shaped, paletteIdentity: 0, supported: true, links: includesLinks ? content.hitLinks : [],
                                    fills: Self.fills(for: content.displayed, lines: shape.lines, positions: origins), decoration: decoration)
    }

    public static func markerRects(content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape) -> [Marker] {
        guard !content.marks.isEmpty else { return [] }
        let origins = shape.lines.map { line in
            let pen = CGFloat(CTLineGetPenOffsetForFlush(line.line, line.flush, shape.size.width))
            return CGPoint(x: pen + line.frame.minX, y: line.frame.minY)
        }
        let layout = LoomHostTextLayout(lines: shape.lines.map(\.line), origins: origins, size: shape.size, lineHeight: shape.lineHeight,
                                        string: content.shaped, paletteIdentity: 0, supported: true)
        return content.marks.compactMap { mark in
            layout?.embeddedRect(for: mark.range).map { Marker(rect: $0.toScreenPixel, value: mark.value) }
        }
    }

    public func frame(for range: NSRange) -> CGRect? {
        var frame: CGRect?
        for (line, origin) in zip(shape.lines, origins) {
            guard let piece = range.intersection(line.range), piece.length > 0 else { continue }
            var descent: CGFloat = 0, leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line.line, nil, &descent, &leading)
            let first = CTLineGetOffsetForStringIndex(line.line, piece.location, nil)
            let last = CTLineGetOffsetForStringIndex(line.line, NSMaxRange(piece), nil)
            let rect = CGRect(x: origin.x + min(first,last), y: origin.y - line.frame.height + 2,
                              width: abs(last - first), height: line.frame.height + ceil(descent - leading))
            frame = frame.map { $0.union(rect) } ?? rect
        }
        return frame
    }

    public func formattedDate(at point: CGPoint, in source: NSAttributedString) -> TextViewFormattedDateData? {
        guard let first = shape.lines.first else { return nil }
        let line = point.y == 0 ? first : shape.lines.first { line in
            line.frame.contains(CGPoint(x: point.x, y: point.y + 5 + line.frame.height / 2))
        } ?? shape.lines.min { left, right in
            abs(point.y + 5 + left.frame.height / 2 - left.frame.midY) < abs(point.y + 5 + right.frame.height / 2 - right.frame.midY)
        } ?? first
        let x = point.x - (shape.size.width - line.frame.width) * line.flush
        let width = CGFloat(CTLineGetTypographicBounds(line.line, nil, nil, nil))
        guard x >= 0, x < width else { return nil }
        let position = CTLineGetStringIndexForPosition(line.line, CGPoint(x: x, y: point.y))
        let index = min(max(0, position), source.length - 1)
        return source.attribute(TextInputAttributes.formattedDate, at: index, effectiveRange: nil) as? TextViewFormattedDateData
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

    private static func fills(for source: NSAttributedString, lines: [TextSystem.AttributedParagraphShape.Line], positions: [CGPoint]) -> [(rect: CGRect, color: CGColor)] {
        let whole = NSRange(location: 0, length: source.length)
        var result: [(rect: CGRect, color: CGColor)] = []
        for (line, position) in zip(lines, positions) {
            guard let valid = line.range.intersection(whole), valid.length > 0 else { continue }
            source.enumerateAttributes(in: valid) { attrs, range, _ in
                let strike = attrs[.strikethroughStyle] != nil && attrs[TextInputAttributes.embedded] == nil
                let underline = attrs[.underlineStyle] != nil || attrs[TextInputAttributes.underline] != nil
                guard strike || underline else { return }
                if !line.isLastAllowedLine && attrs[TextInputAttributes.customEmoji] != nil { return }
                let start = floor(CTLineGetOffsetForStringIndex(line.line, range.location, nil))
                var end = ceil(CTLineGetOffsetForStringIndex(line.line, min(NSMaxRange(range), NSMaxRange(line.range)), nil))
                if line.isLastAllowedLine {
                    let visibleStart = CTLineGetStringIndexForPosition(line.line, CGPoint(x: start, y: line.frame.minY))
                    if start > 0 && end == 0 { end = line.frame.width }
                    if start == 0 && !NSLocationInRange(visibleStart, range) { return }
                }
                let color = (attrs[.foregroundColor] as? NSColor ?? presentation.colors.text).cgColor
                let x = min(start, end) + position.x
                let width = abs(end - start)
                if strike {
                    let font = (attrs[.font] as? NSFont) ?? .normal(.text)
                    result.append((CGRect(x: x, y: position.y - CTFontGetCapHeight(font) / 2, width: width, height: .borderSize), color))
                }
                if underline { result.append((CGRect(x: x, y: position.y + 1, width: width, height: .borderSize), color)) }
            }
        }
        return result
    }

    private static func drawBlock(_ frame: CGRect, data: TextViewBlockQuoteData, selected: Bool, usesNativeArtwork: Bool, in ctx: CGContext) {
        let radius: CGFloat = 3
        let background = (data.isCode ? data.colors.tertiary ?? data.colors.main : data.colors.main).withAlphaComponent(data.isCode ? 0.25 : 0.1).cgColor
        if selected {
            ctx.setFillColor(background)
            ctx.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.fillPath()
        } else {
            fillBlock(frame, radius: radius, color: background, in: ctx)
        }
        if !data.isCode, let icon = usesNativeArtwork ? TextViewBlockQuoteData.displayIcon : NSImage(named: "Icon_Quote")?.precomposed() {
            let size = icon.backingSize
            let rect = CGRect(x: frame.maxX - 4 - size.width, y: frame.minY + 4, width: size.width, height: size.height)
            ctx.saveGState()
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.translateBy(x: -rect.midX, y: -rect.midY)
            ctx.clip(to: rect, mask: icon)
            ctx.setFillColor(data.colors.main.cgColor)
            ctx.fill(rect)
            ctx.restoreGState()
        }
        ctx.saveGState()
        drawBlockQuoteLine(ctx: ctx, blockFrame: frame, radius: radius, lineWidth: 3, tintColor: data.colors.main, secondaryTintColor: data.colors.secondary, tertiaryTintColor: data.colors.tertiary)
        ctx.restoreGState()
        if let header = data.header {
            let headerHeight: CGFloat = 22
            ctx.setFillColor(data.colors.main.withAlphaComponent(0.2).cgColor)
            ctx.drawRoundedRect(rect: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: headerHeight), topLeftRadius: radius, topRightRadius: radius)
            ctx.saveGState()
            header.1.draw(CGRect(x: frame.minX + 8, y: frame.minY + (headerHeight - header.0.size.height) / 2 - 1, width: header.0.size.width, height: header.0.size.height), in: ctx, backingScaleFactor: max(1, abs(ctx.ctm.a)), backgroundColor: .clear)
            ctx.restoreGState()
            let copyIcon = usesNativeArtwork ? TextViewBlockQuoteData.displayCopyIcon(data.colors.main) :
                NSImage(named: "Icon_CopyCode")?.precomposed(data.colors.main, flipVertical: true)
            if let icon = copyIcon {
                let size = icon.backingSize
                ctx.draw(icon, in: CGRect(x: frame.width - size.width - 3, y: frame.minY + (headerHeight - size.height) / 2, width: size.width, height: size.height))
            }
        }
    }

    private static func fillBlock(_ frame: CGRect, radius: CGFloat, color: CGColor, in ctx: CGContext) {
        let transform = ctx.ctm
        let device = frame.applying(transform)
        let inset = radius * max(abs(transform.a), abs(transform.d)) + 1
        let minX = ceil(device.minX + inset), minY = ceil(device.minY + inset)
        let maxX = floor(device.maxX - inset), maxY = floor(device.maxY - inset)
        let path = CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.setFillColor(color)
        guard transform.b == 0, transform.c == 0, transform.a == transform.a.rounded(), transform.d == transform.d.rounded(), maxX > minX, maxY > minY else {
            ctx.addPath(path)
            ctx.fillPath()
            return
        }
        let inner = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        let outer = CGRect(x: floor(device.minX), y: floor(device.minY), width: ceil(device.maxX) - floor(device.minX), height: ceil(device.maxY) - floor(device.minY))
        let inverse = transform.inverted()
        let strips = [CGRect(x: outer.minX, y: outer.minY, width: outer.width, height: inner.minY - outer.minY),
                      CGRect(x: outer.minX, y: inner.maxY, width: outer.width, height: outer.maxY - inner.maxY),
                      CGRect(x: outer.minX, y: inner.minY, width: inner.minX - outer.minX, height: inner.height),
                      CGRect(x: inner.maxX, y: inner.minY, width: outer.maxX - inner.maxX, height: inner.height)]
        ctx.saveGState()
        ctx.setBlendMode(.copy)
        ctx.fill(inner.applying(inverse))
        ctx.restoreGState()
        for strip in strips where strip.width > 0 && strip.height > 0 {
            ctx.saveGState()
            ctx.clip(to: strip.applying(inverse))
            ctx.addPath(path)
            ctx.fillPath()
            ctx.restoreGState()
        }
    }
}

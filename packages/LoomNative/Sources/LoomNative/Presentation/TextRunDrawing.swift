import Cocoa
import ColorPalette

public func drawShapedTextLine(_ line: CTLine, in context: CGContext, at position: CGPoint) {
    var drawnGlyphCount = 0
    drawTextLineRuns(line, in: context, at: position, drawnGlyphCount: &drawnGlyphCount)
}

@inline(__always)
func drawTextLineRuns(_ line: CTLine, in context: CGContext, at position: CGPoint? = nil, maximumGlyphCount: Int? = nil, drawnGlyphCount: inout Int) {
    let runs = CTLineGetGlyphRuns(line)
    if let maximumGlyphCount {
        for index in 0..<CFArrayGetCount(runs) {
            let run = unsafeBitCast(CFArrayGetValueAtIndex(runs, index), to: CTRun.self)
            let glyphCount = CTRunGetGlyphCount(run)
            if let position {
                context.textPosition = position
            }
            if drawnGlyphCount >= maximumGlyphCount {
                break
            }
            let count = max(0, min(glyphCount, maximumGlyphCount - drawnGlyphCount))
            drawTextRun(run, in: context, range: CFRange(location: 0, length: count))
            drawnGlyphCount += glyphCount
        }
    } else {
        for index in 0..<CFArrayGetCount(runs) {
            let run = unsafeBitCast(CFArrayGetValueAtIndex(runs, index), to: CTRun.self)
            let glyphCount = CTRunGetGlyphCount(run)
            if let position {
                context.textPosition = position
            }
            drawTextRun(run, in: context, range: CFRange(location: 0, length: glyphCount))
        }
    }
}

private func drawTextRun(_ run: CTRun, in context: CGContext, range: CFRange) {
    let filter = presentation.contentFilter
    if !filter.isIdentity, isColorGlyphRun(run) {
        drawFilteredRun(run, in: context, range: range, filter: filter)
    } else {
        CTRunDraw(run, context, range)
    }
}

private func isColorGlyphRun(_ run: CTRun) -> Bool {
    let attributes = CTRunGetAttributes(run) as NSDictionary
    guard let value = attributes[kCTFontAttributeName], CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID() else {
        return false
    }
    return CTFontGetSymbolicTraits(value as! CTFont).contains(.traitColorGlyphs)
}

private func drawFilteredRun(_ run: CTRun, in context: CGContext, range: CFRange, filter: ContentFilter) {
    let text = context.textMatrix
    let placement = CGAffineTransform(a: text.a, b: text.b, c: text.c, d: text.d, tx: context.textPosition.x, ty: context.textPosition.y)
    let bounds = CTRunGetImageBounds(run, nil, range).applying(placement).insetBy(dx: -1, dy: -1).integral
    let ctm = context.ctm
    let scale = max(1, abs(ctm.a * ctm.d - ctm.b * ctm.c).squareRoot())
    let width = Int((bounds.width * scale).rounded(.up))
    let height = Int((bounds.height * scale).rounded(.up))
    let colorSpace = context.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
    guard !bounds.isNull, width > 0, height > 0, width <= 4096, height <= 4096, let offscreen = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let pixels = offscreen.data else {
        CTRunDraw(run, context, range)
        return
    }
    offscreen.scaleBy(x: scale, y: scale)
    if ctm.d < 0 {
        offscreen.translateBy(x: 0, y: bounds.height)
        offscreen.scaleBy(x: 1, y: -1)
    }
    offscreen.translateBy(x: -bounds.minX, y: -bounds.minY)
    offscreen.textMatrix = text
    offscreen.textPosition = context.textPosition
    CTRunDraw(run, offscreen, range)
    filter.applyBGRA(pixels, width: width, height: height, bytesPerRow: offscreen.bytesPerRow)
    guard let image = offscreen.makeImage() else {
        CTRunDraw(run, context, range)
        return
    }
    context.saveGState()
    if ctm.d < 0 {
        context.translateBy(x: 0, y: bounds.minY + bounds.maxY)
        context.scaleBy(x: 1, y: -1)
    }
    context.draw(image, in: bounds)
    context.restoreGState()
}

import AppKit
import CoreText
import PlatformServices

extension PlatformFormulaDrawing {
    public func image(color: NSColor) -> NSImage {
        let ink = color.cgColor
        return NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: context, color: ink)
            return true
        }
    }

    public func bitmap(scale: CGFloat, color: CGColor) -> CGImage? {
        let width = Int(ceil(size.width * scale)), height = Int(ceil(size.height * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        draw(in: context, color: color)
        return context.makeImage()
    }

    func draw(in context: CGContext, color: CGColor) {
        guard let font = font as? MacFormulaFont else { return }
        context.saveGState()
        context.setFillColor(color)
        context.setStrokeColor(color)
        for mark in marks {
            context.saveGState()
            switch mark {
            case let .glyphs(glyphs, offsets, size, stretch, origin):
                context.translateBy(x: origin.x, y: origin.y)
                context.scaleBy(x: stretch, y: 1)
                context.textPosition = .zero
                CTFontDrawGlyphs(font.sized(size), glyphs, offsets, min(glyphs.count, offsets.count), context)
            case let .text(text, size, point, origin):
                context.translateBy(x: origin.x, y: origin.y)
                context.textPosition = point
                CTLineDraw(font.line(text, size: size, color: color), context)
            case let .line(start, end, thickness, round):
                context.move(to: start)
                context.addLine(to: end)
                context.setLineWidth(thickness)
                context.setLineCap(round ? .round : .butt)
                context.strokePath()
            }
            context.restoreGState()
        }
        context.restoreGState()
    }
}

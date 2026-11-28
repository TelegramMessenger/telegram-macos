import Foundation
import CoreGraphics
import CoreText

public enum AIAgentAvatarArtwork {
    public static let palettes: [(start: UInt32, end: UInt32)] = [
        (0xFF9A62, 0xEE3B57),
        (0x52E6C6, 0x0B94A0),
        (0xFF8EC8, 0xE5337C),
        (0xE6F466, 0x86BF23),
        (0xB894FF, 0x6A33E6),
        (0xFFC548, 0xFA6E1E),
        (0x63DAFF, 0x1A84E6),
        (0x9DAEC9, 0x4B5978),
        (0x86EB86, 0x1FA14A),
        (0xF08CFF, 0xB12FD4),
        (0xFFE36A, 0xEC9A0C),
        (0x84A6FF, 0x3B4CE6),
    ]

    public static let shapes = 6

    public static func colors(palette: Int) -> (start: CGColor, end: CGColor) {
        let pair = palettes[wrap(palette, palettes.count)]
        return (color(pair.start), color(pair.end))
    }

    public static func image(emoji: String, palette: Int, shape: Int, size: CGFloat, drawsEmoji: Bool = true, flipped: Bool = false) -> CGImage? {
        let pixel = Int(max(1, size.rounded(.up)))
        let side = CGFloat(pixel)
        guard let context = CGContext(data: nil, width: pixel, height: pixel, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        if flipped {
            context.translateBy(x: 0, y: side)
            context.scaleBy(x: 1, y: -1)
        }
        context.interpolationQuality = .high
        context.addEllipse(in: CGRect(x: 0, y: 0, width: side, height: side))
        context.clip()
        let pair = colors(palette: palette)
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: [pair.start, pair.end] as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: side * 0.12, y: side * 0.94), end: CGPoint(x: side * 0.88, y: side * 0.06), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        drawShape(wrap(shape, shapes), in: context, side: side)
        if drawsEmoji {
            drawEmoji(emoji, in: context, side: side)
        }
        return context.makeImage()
    }

    private static let colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    private static func wrap(_ value: Int, _ count: Int) -> Int {
        return ((value % count) + count) % count
    }

    private static func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
        let components = [CGFloat((hex >> 16) & 0xff) / 255, CGFloat((hex >> 8) & 0xff) / 255, CGFloat(hex & 0xff) / 255, alpha]
        return CGColor(colorSpace: colorSpace, components: components) ?? CGColor(gray: 1, alpha: alpha)
    }

    private static func white(_ alpha: CGFloat) -> CGColor {
        return CGColor(colorSpace: colorSpace, components: [1, 1, 1, alpha]) ?? CGColor(gray: 1, alpha: alpha)
    }

    private static func polar(center: CGPoint, steps: Int = 240, radius: (CGFloat) -> CGFloat) -> CGPath {
        let path = CGMutablePath()
        for step in 0 ..< steps {
            let angle = CGFloat(step) / CGFloat(steps) * .pi * 2
            let r = radius(angle)
            let point = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
            if step == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()
        return path
    }

    private static func roundedStar(center: CGPoint, points: Int, outer: CGFloat, inner: CGFloat, tip: CGFloat, notch: CGFloat) -> CGPath {
        var vertices: [(point: CGPoint, radius: CGFloat)] = []
        for index in 0 ..< points * 2 {
            let angle = CGFloat.pi / 2 + CGFloat(index) * .pi / CGFloat(points)
            let r = index % 2 == 0 ? outer : inner
            vertices.append((CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r), index % 2 == 0 ? tip : notch))
        }
        let path = CGMutablePath()
        let last = vertices[vertices.count - 1].point
        let first = vertices[0].point
        path.move(to: CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2))
        for index in 0 ..< vertices.count {
            let current = vertices[index]
            let next = vertices[(index + 1) % vertices.count].point
            path.addArc(tangent1End: current.point, tangent2End: next, radius: current.radius)
        }
        path.closeSubpath()
        return path
    }

    private static func wave(side: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let steps = 96
        let amplitude = side * 0.045
        let length = side * 0.62
        let top = side * 0.48
        let bottom = side * 0.16
        for step in 0 ... steps {
            let x = CGFloat(step) / CGFloat(steps) * side
            let y = top + sin(x / length * .pi * 2 + 0.4) * amplitude
            if step == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        for step in (0 ... steps).reversed() {
            let x = CGFloat(step) / CGFloat(steps) * side
            path.addLine(to: CGPoint(x: x, y: bottom + sin(x / length * .pi * 2 + 0.4 + .pi * 0.85) * amplitude))
        }
        path.closeSubpath()
        return path
    }

    private static func shapePath(_ shape: Int, side: CGFloat) -> (path: CGPath, evenOdd: Bool) {
        let center = CGPoint(x: side / 2, y: side / 2)
        let half = side / 2
        switch shape {
        case 0:
            return (polar(center: center) { angle in
                half * (0.78 + 0.09 * sin(3 * angle + 0.6) + 0.05 * sin(2 * angle + 2.1) + 0.025 * sin(5 * angle + 1.2))
            }, false)
        case 1:
            let a = half * 0.7
            return (polar(center: center) { angle in
                let n: CGFloat = 4.2
                return a / pow(pow(abs(cos(angle + .pi / 12)), n) + pow(abs(sin(angle + .pi / 12)), n), 1 / n)
            }, false)
        case 2:
            return (polar(center: center, steps: 360) { angle in
                half * (0.62 + 0.28 * pow(abs(cos(4 * angle)), 0.8))
            }, false)
        case 3:
            let path = CGMutablePath()
            path.addEllipse(in: CGRect(x: center.x - half * 0.88, y: center.y - half * 0.88, width: half * 1.76, height: half * 1.76))
            path.addEllipse(in: CGRect(x: center.x - half * 0.58, y: center.y - half * 0.58, width: half * 1.16, height: half * 1.16))
            return (path, true)
        case 4:
            return (roundedStar(center: CGPoint(x: center.x, y: center.y - half * 0.03), points: 5, outer: half * 0.94, inner: half * 0.5, tip: half * 0.16, notch: half * 0.1), false)
        default:
            return (wave(side: side), false)
        }
    }

    private static func drawShape(_ shape: Int, in context: CGContext, side: CGFloat) {
        let shape = shapePath(shape, side: side)
        context.saveGState()
        context.addPath(shape.path)
        context.clip(using: shape.evenOdd ? .evenOdd : .winding)
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: [white(0.46), white(0.28)] as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: side * 0.3, y: side), end: CGPoint(x: side * 0.7, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        context.restoreGState()
    }

    private static let fallbackEmoji = "✨"

    private static func drawEmoji(_ emoji: String, in context: CGContext, side: CGFloat) {
        guard let first = emoji.first.map(String.init) else {
            return
        }
        let reference: CGFloat = 100
        var glyph = first
        var referenceLine = line(glyph, size: reference)
        if !renders(referenceLine) {
            glyph = fallbackEmoji
            referenceLine = line(glyph, size: reference)
        }
        let referenceBounds = CTLineGetImageBounds(referenceLine, context)
        let extent = max(referenceBounds.width, referenceBounds.height)
        guard extent > 0 else {
            return
        }
        let fontSize = reference * side * 0.56 / extent
        let line = line(glyph, size: fontSize)
        let bounds = CTLineGetImageBounds(line, context)
        context.saveGState()
        context.textMatrix = .identity
        context.setShadow(offset: CGSize(width: 0, height: -side * 0.014), blur: side * 0.05, color: CGColor(gray: 0, alpha: 0.28))
        context.textPosition = CGPoint(x: (side - bounds.width) / 2 - bounds.minX, y: (side - bounds.height) / 2 - bounds.minY)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private static func renders(_ line: CTLine) -> Bool {
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        return !runs.isEmpty && runs.allSatisfy { run in
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = attributes[kCTFontAttributeName as String] else {
                return true
            }
            return CTFontCopyPostScriptName(value as! CTFont) as String != "LastResort"
        }
    }

    private static func line(_ text: String, size: CGFloat) -> CTLine {
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, size, nil)
        let attributed = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): white(1)])
        return CTLineCreateWithAttributedString(attributed)
    }
}

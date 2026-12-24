import CoreGraphics

public final class MacVectorCanvas {
    public typealias Image = CGImage
    public typealias Color = CGColor

    private let context: CGContext

    public init?(size: CGSize, scale: CGFloat) {
        let width = ceil(size.width * scale), height = ceil(size.height * scale)
        guard width.isFinite, height.isFinite, width >= 1, height >= 1, width <= 16384, height <= 16384, width * height <= 16_777_216, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: Int(width) * 4, space: space, bitmapInfo: MacRasterLayout.bgra.info) else { return nil }
        self.context = context
        context.scaleBy(x: scale, y: scale)
    }

    public func translate(_ x: CGFloat, _ y: CGFloat) { context.translateBy(x: x, y: y) }
    public func scale(_ x: CGFloat, _ y: CGFloat) { context.scaleBy(x: x, y: y) }
    public func clear(_ rect: CGRect) { context.clear(rect) }

    public func fill(_ rect: CGRect, _ color: CGColor) {
        context.setFillColor(color)
        context.fill(rect)
    }

    public func setInk(white: CGFloat, alpha: CGFloat, isStroke: Bool) {
        if isStroke { context.setStrokeColor(red: white, green: white, blue: white, alpha: alpha) } else { context.setFillColor(red: white, green: white, blue: white, alpha: alpha) }
    }

    public func setInk(_ color: CGColor?, alpha: CGFloat, isStroke: Bool) {
        let ink = (color ?? CGColor(red: 0, green: 0, blue: 0, alpha: 1)).copy(alpha: alpha)
        guard let ink else { return }
        if isStroke { context.setStrokeColor(ink) } else { context.setFillColor(ink) }
    }

    public func setLine(width: CGFloat, miterLimit: CGFloat, cap: Int32, join: Int32) {
        context.setMiterLimit(miterLimit)
        context.setLineWidth(width)
        context.setLineCap(CGLineCap(rawValue: cap) ?? .butt)
        context.setLineJoin(CGLineJoin(rawValue: join) ?? .miter)
    }

    public func beginPath() { context.beginPath() }
    public func move(to point: CGPoint) { context.move(to: point) }
    public func line(to point: CGPoint) { context.addLine(to: point) }
    public func curve(_ first: CGPoint, _ second: CGPoint, to end: CGPoint) { context.addCurve(to: end, control1: first, control2: second) }
    public func closePath() { context.closePath() }
    public func fillPath(isEvenOdd: Bool) { context.fillPath(using: isEvenOdd ? .evenOdd : .winding) }
    public func strokePath() { context.strokePath() }
    public func image() -> CGImage? { context.makeImage() }

    public func stamp(_ image: CGImage, in slot: CGRect, angle: CGFloat, isPattern: Bool) {
        let fit = min(slot.size.width / CGFloat(image.width), slot.size.height / CGFloat(image.height)), size = CGSize(width: CGFloat(image.width) * fit, height: CGFloat(image.height) * fit)
        let rect = CGRect(x: slot.midX - size.width * 0.5, y: slot.midY - size.height * 0.5, width: size.width, height: size.height)
        context.saveGState()
        context.clip(to: slot)
        context.translateBy(x: rect.midX, y: rect.midY)
        context.rotate(by: angle)
        context.translateBy(x: -rect.midX, y: -rect.midY)
        context.translateBy(x: 0, y: rect.minY * 2 + rect.height)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: rect)
        if isPattern {
            context.setBlendMode(.sourceAtop)
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            context.fill(rect)
        }
        context.restoreGState()
    }
}

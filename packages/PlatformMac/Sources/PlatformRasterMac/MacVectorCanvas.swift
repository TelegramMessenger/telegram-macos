import CoreGraphics
import Foundation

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

    public static func rgba(_ color: CGColor) -> (Float, Float, Float, Float) {
        let target = CGColorSpace(name: CGColorSpace.sRGB).flatMap { color.converted(to: $0, intent: .defaultIntent, options: nil) } ?? color
        guard let parts = target.components else { return (0, 0, 0, Float(color.alpha)) }
        if parts.count >= 4 { return (Float(parts[0]), Float(parts[1]), Float(parts[2]), Float(parts[3])) }
        if parts.count == 2 { return (Float(parts[0]), Float(parts[0]), Float(parts[0]), Float(parts[1])) }
        return (0, 0, 0, Float(color.alpha))
    }

    public static func image(width: Int, height: Int, bgra: [UInt8]) -> CGImage? {
        guard width > 0, height > 0, bgra.count == width * height * 4,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bgra) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: MacRasterLayout.bgra.info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    public static func bgra(of image: CGImage) -> (width: Int, height: Int, pixels: [UInt8])? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, width <= 16384, height <= 16384, width * height <= 16_777_216,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let data = image.bytes(in: space, .bgra, limit: width * height * 4),
              data.count == width * height * 4 else { return nil }
        return (width, height, [UInt8](data))
    }
}

import Foundation
import CoreGraphics
import UniqueGiftRenderer

private func imageByteCost(_ image: CGImage) -> Int { image.bytesPerRow * image.height }

public final class MacGiftGlyph {
    public let mask: CGImage
    private let lock = NSLock()
    private var builtTemplate: CGImage?

    public init?(image: CGImage) {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            return nil
        }
        let rect = CGRect(x: 0.0, y: 0.0, width: CGFloat(width), height: CGFloat(height))
        context.setFillColor(gray: 1.0, alpha: 1.0)
        if !image.isMask {
            context.fill(rect)
            context.setBlendMode(.destinationIn)
        }
        context.draw(image, in: rect)
        guard let mask = context.makeImage() else {
            return nil
        }
        self.mask = mask
    }

    public var template: CGImage {
        self.lock.lock()
        defer { self.lock.unlock() }
        if let template = self.builtTemplate {
            return template
        }
        let template = MacGiftBackgroundRenderer.makeGlyphTemplate(fromMask: self.mask) ?? self.mask
        self.builtTemplate = template
        return template
    }

    var hasTemplate: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.builtTemplate != nil
    }

    var byteCost: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return imageByteCost(mask) + (builtTemplate.map(imageByteCost) ?? 0)
    }
}

public enum MacGiftBackgroundRenderer {
    public static let colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    public static func color(_ rgb: UInt32, alpha: CGFloat = 1.0) -> CGColor {
        let components: [CGFloat] = [
            CGFloat((rgb >> 16) & 0xff) / 255.0,
            CGFloat((rgb >> 8) & 0xff) / 255.0,
            CGFloat(rgb & 0xff) / 255.0,
            alpha
        ]
        return CGColor(colorSpace: colorSpace, components: components) ?? CGColor(gray: 0.0, alpha: alpha)
    }

    public static func makeGlyphTemplate(fromMask mask: CGImage) -> CGImage? {
        let width = mask.width
        let height = mask.height
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        let rect = CGRect(x: 0.0, y: 0.0, width: CGFloat(width), height: CGFloat(height))
        context.clip(to: rect, mask: mask)
        context.setFillColor(color(0xffffff))
        context.fill(rect)
        return context.makeImage()
    }

    public static func renderColorSpace(_ target: CGColorSpace?) -> CGColorSpace {
        guard let target = target, target.model == .rgb, target.supportsOutput else {
            return colorSpace
        }
        return target
    }

    public static func makeImage(geometry: UniqueGiftBackgroundGeometry, colors: UniqueGiftColors, glyph: CGImage?, scale: CGFloat, colorSpace targetColorSpace: CGColorSpace? = nil, placeholder: Bool = false) -> CGImage? {
        let pixelWidth = Int(ceil(geometry.size.width * scale))
        let pixelHeight = Int(ceil(geometry.size.height * scale))
        guard pixelWidth > 0, pixelHeight > 0, let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0, space: renderColorSpace(targetColorSpace), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        context.translateBy(x: 0.0, y: placeholder ? 0.0 : CGFloat(pixelHeight))
        context.scaleBy(x: scale, y: placeholder ? scale : -scale)
        let layers = UniqueGiftBackgroundLayers(geometry: geometry, colors: colors, hasGlyph: glyph != nil, placeholder: placeholder)
        if layers.cornerRadius > 0.0 {
            context.addPath(CGPath(roundedRect: layers.bounds, cornerWidth: layers.cornerRadius, cornerHeight: layers.cornerRadius, transform: nil))
            if !placeholder { context.clip() }
        }
        if let fill = layers.fill {
            context.setFillColor(color(fill))
            if placeholder && layers.cornerRadius > 0 { context.fillPath() } else { context.fill(layers.bounds) }
        }
        for layer in layers.gradients {
            draw(layer, glyph: glyph, scale: scale, in: context)
        }
        return context.makeImage()
    }

    private static func draw(_ layer: UniqueGiftGradientLayer, glyph: CGImage?, scale: CGFloat, in context: CGContext) {
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: layer.stops.map { color($0.rgb, alpha: $0.alpha) } as CFArray, locations: layer.stops.map { $0.location }) else {
            return
        }
        context.saveGState()
        defer { context.restoreGState() }
        if let items = layer.glyphMask {
            let transform = context.ctm
            let frame = layer.clip.applying(transform).integral.intersection(CGRect(x: 0, y: 0, width: context.width, height: context.height))
            guard let glyph = glyph, let mask = makePatternMask(items: items, glyph: glyph, frame: frame, transform: transform) else {
                return
            }
            context.concatenate(transform.inverted())
            context.clip(to: frame, mask: mask)
            context.concatenate(transform)
        }
        context.clip(to: layer.clip)
        context.translateBy(x: layer.ellipse.center.x, y: layer.ellipse.center.y)
        context.scaleBy(x: layer.ellipse.radii.width, y: layer.ellipse.radii.height)
        context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0.0, endCenter: .zero, endRadius: 1.0, options: [.drawsAfterEndLocation])
    }

    private static func makePatternMask(items: [UniqueGiftPatternItem], glyph: CGImage, frame: CGRect, transform: CGAffineTransform) -> CGImage? {
        guard !frame.isEmpty, let context = CGContext(data: nil, width: Int(frame.width), height: Int(frame.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            return nil
        }
        context.interpolationQuality = .high
        context.setBlendMode(.screen)
        context.translateBy(x: -frame.minX, y: -frame.minY)
        for item in items {
            context.setAlpha(item.alpha)
            context.draw(glyph, in: item.frame.applying(transform))
        }
        return context.makeImage()
    }
}

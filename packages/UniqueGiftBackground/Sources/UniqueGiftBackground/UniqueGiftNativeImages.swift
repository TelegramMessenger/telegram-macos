import Foundation
import LoomCore
import LoomUI
import PlatformServices
import TelegramRust

public final class UniqueGiftGlyph {
    let alpha: [UInt8]
    public let template: LoomPixelImage

    public init?(image: LoomPixelImage) {
        let width = image.width, height = image.height
        var alpha: [UInt8] = []
        if let pixels = PlatformImage(image).pixels?.premultipliedRGBA {
            alpha = stride(from: pixels.startIndex + 3, to: pixels.endIndex, by: 4).map { pixels[$0] }
        } else {
            var drawing = LoomPictureDrawing(size: CGSize(width: width, height: height), space: UniqueGiftBackgroundKey.renderSpace(nil))
            drawing.draw(image, in: drawing.bounds)
            _ = drawing.image { pixels, w, h, bpr in
                alpha.reserveCapacity(w * h)
                for y in 0 ..< h {
                    for x in 0 ..< w {
                        alpha.append(pixels[y * bpr + x * 4 + 3])
                    }
                }
            }
        }
        let white = alpha.reduce(into: [UInt8]()) { $0 += repeatElement($1, count: 4) }
        guard alpha.count == width * height, let template = LoomBitmap.image(white, width: width, height: height, bytesPerRow: width * 4, space: UniqueGiftBackgroundKey.renderSpace(nil)) else { return nil }
        (self.alpha, self.template) = (alpha, template)
    }
}

public struct UniqueGiftBackgroundKey: Hashable {
    let style: UniqueGiftBackgroundStyle
    let size: CGSize
    let colors: UniqueGiftColors
    var glyphId: Int64?
    let scale: CGFloat
    let colorSpace: LoomColorSpace

    public init(style: UniqueGiftBackgroundStyle, size: CGSize, colors: UniqueGiftColors, glyphId: Int64?, scale: CGFloat, renderSpace: LoomColorSpace) {
        (self.style, self.size, self.colors) = (style, size, colors)
        (self.glyphId, self.scale, self.colorSpace) = (glyphId, scale, renderSpace)
    }

    #if canImport(CoreGraphics)
    static func renderSpace(_ target: LoomColorSpace?) -> LoomColorSpace {
        guard let target, target.model == .rgb, target.supportsOutput else { return LoomRasterSpace.sRGB }
        return target
    }

    private func converted(_ color: SIMD3<Double>) -> SIMD3<Double> {
        guard colorSpace != LoomRasterSpace.sRGB,
              let native = PlatformColor(red: CGFloat(color.x), green: CGFloat(color.y), blue: CGFloat(color.z)).cgColor.converted(to: colorSpace, intent: .defaultIntent, options: nil),
              let parts = native.components, parts.count == 4 else { return color }
        return SIMD3(Double(parts[0]), Double(parts[1]), Double(parts[2])).clamped(lowerBound: SIMD3(), upperBound: SIMD3(repeating: 1))
    }
    #else
    static func renderSpace(_ target: LoomColorSpace?) -> LoomColorSpace { LoomColorSpace(name: LoomColorSpace.sRGB)! }

    private func converted(_ color: SIMD3<Double>) -> SIMD3<Double> { color }
    #endif

    public func render(glyph: UniqueGiftGlyph?, placeholder: Bool = false) -> LoomPixelImage? {
        guard let columns = UInt16(exactly: (size.width * scale).rounded(.up)), let height = UInt16(exactly: (size.height * scale).rounded(.up)), columns > 0, height > 0 else { return nil }
        let parts = style.parts, glyph = placeholder ? nil : glyph
        var flags: UInt64 = glyph == nil ? 0 : 4
        var numbers = parts.values.map(Double.init) + [Double(size.width), Double(size.height), Double(scale)]
        func append(_ color: SIMD3<Double>) {
            let color = converted(color)
            numbers += [color.x, color.y, color.z]
        }
        let (center, edge, pattern) = (components(colors.center), components(colors.edge), components(colors.pattern))
        if !parts.patternOnly {
            flags |= placeholder ? 1 : 3
            append(edge)
            if !placeholder { (0 ... 16).forEach { append(center + (edge - center) * (Double($0) / 16)) } }
        }
        if glyph != nil { append(pattern) }
        var input: [UInt8] = []
        for word in [flags, UInt64(parts.kind.utf8.first!)] + numbers.map(\.bitPattern) { input.append(littleEndian: word) }
        if let glyph {
            input.append(littleEndian: UInt64(glyph.template.width))
            input.append(littleEndian: UInt64(glyph.template.height))
            input += glyph.alpha
        }
        let bytesPerRow = LoomBitmap.rowBytes(Int(columns))
        var bgra = [UInt8](repeating: 0, count: bytesPerRow * Int(height))
        guard telegram_gift_background_render(0, input, input.count, &bgra, bgra.count) == TELEGRAM_RUST_DONE else { return nil }
        return LoomBitmap.image(bgra, width: Int(columns), height: Int(height), bytesPerRow: bytesPerRow, space: colorSpace)
    }

    private func components(_ rgb: UInt32) -> SIMD3<Double> {
        SIMD3(Double(rgb >> 16), Double(rgb >> 8 & 0xff), Double(rgb & 0xff)) / 255
    }
}

public typealias UniqueGiftBackgroundCache = MemoryCache<UniqueGiftBackgroundKey, LoomPixelImage>

extension MemoryCache where Key == UniqueGiftBackgroundKey {
    func background(for key: Key, byteCost: (Value) -> Int, render: () -> Value?) -> Value? {
        if let image = value(forKey: key) { return image }
        guard let image = render() else { return nil }
        var plain = key
        plain.glyphId = nil
        insert(image, forKey: key, cost: byteCost(image), replacing: plain)
        return image
    }
}

extension MemoryCache where Key == UniqueGiftBackgroundKey, Value == LoomPixelImage {
    public static let shared = UniqueGiftBackgroundCache(maximumCost: 16 * 1024 * 1024, idleTimeout: 5.0 * 60.0, unusedTimeout: 60.0, isHeld: isHeldElsewhere, expiresOnUse: false, keepsOversized: true, sweepInterval: 30.0, sweepLeeway: .seconds(3), sweepQueue: DispatchQueue(label: "org.telegram.uniqueGiftBackgroundCache.sweep", qos: .utility), clock: { Date.timeIntervalSinceReferenceDate })

    func image(for key: UniqueGiftBackgroundKey, glyph: UniqueGiftGlyph?) -> LoomPixelImage? {
        background(for: key, byteCost: { $0.bytesPerRow * $0.height }) { key.render(glyph: glyph) }
    }
}

func isHeldElsewhere<Image: AnyObject>(_ image: inout Image?) -> Bool {
    let reference = { [weak image = image] in image }
    image = nil
    image = reference()
    return image != nil
}

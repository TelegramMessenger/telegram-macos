import Foundation
import LoomCore
import LoomUI
import PlatformServices
import UniqueGiftRenderer
#if os(macOS)
import PlatformGiftMac

public typealias UniqueGiftGlyph = MacGiftGlyph

extension UniqueGiftBackgroundRequest where Space == LoomColorSpace {
    static func renderSpace(_ target: LoomColorSpace?) -> LoomColorSpace {
        MacGiftBackgroundRenderer.renderColorSpace(target)
    }

    public func render(glyph: UniqueGiftGlyph?, placeholder: Bool = false) -> LoomPixelImage? {
        MacGiftBackgroundRenderer.makeImage(geometry: geometry, colors: colors, glyph: glyph?.mask, scale: scale, colorSpace: colorSpace, placeholder: placeholder)
    }
}
#else
public final class UniqueGiftGlyph {
    let mask: UniqueGiftGlyphMask
    public let template: LoomPixelImage

    public init?(image: LoomPixelImage) {
        guard let pixels = PlatformImage(image).pixels,
              let mask = UniqueGiftGlyphMask(width: image.width, height: image.height, premultipliedRGBA: pixels.premultipliedRGBA),
              let template = mask.whitePixels.image(in: UniqueGiftBackgroundKey.renderSpace(nil)) else { return nil }
        (self.mask, self.template) = (mask, template)
    }
}

extension UniqueGiftPixels {
    func image(in space: LoomColorSpace) -> LoomPixelImage? {
        #if canImport(CoreGraphics)
        return LoomBitmap.image(bgra, width: width, height: height, bytesPerRow: bytesPerRow, space: space)
        #else
        return LoomPixelImage(width: width, height: height, bytesPerRow: bytesPerRow, pixels: bgra)
        #endif
    }
}

extension UniqueGiftBackgroundRequest where Space == LoomColorSpace {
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
        UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: glyph?.mask, scale: scale, placeholder: placeholder, convert: converted)?.image(in: colorSpace)
    }
}
#endif

public typealias UniqueGiftGlyphCache = UniqueGiftGlyphStore<UniqueGiftGlyph>
public typealias UniqueGiftBackgroundKey = UniqueGiftBackgroundRequest<LoomColorSpace>
public typealias UniqueGiftBackgroundCache = UniqueGiftImageCache<UniqueGiftBackgroundKey, LoomPixelImage>

extension MemoryCache where Key == UniqueGiftBackgroundKey, Value == LoomPixelImage {
    public static let shared = UniqueGiftBackgroundCache(costLimit: 16 * 1024 * 1024, idleTimeout: 5.0 * 60.0, unusedIdleTimeout: 60.0, isHeld: isHeldElsewhere, sweepInterval: 30.0, queue: DispatchQueue(label: "org.telegram.uniqueGiftBackgroundCache.sweep", qos: .utility))

    func image(for key: UniqueGiftBackgroundKey, glyph: UniqueGiftGlyph?) -> LoomPixelImage? {
        background(for: key, byteCost: { $0.bytesPerRow * $0.height }) { key.render(glyph: glyph) }
    }
}

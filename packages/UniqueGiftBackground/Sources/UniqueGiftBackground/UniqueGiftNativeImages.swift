import Foundation
import LoomCore
import LoomUI
import PlatformServices
import UniqueGiftRenderer

public final class UniqueGiftGlyph {
    let mask: UniqueGiftGlyphMask
    public let template: LoomPixelImage

    public init?(image: LoomPixelImage) {
        let mask: UniqueGiftGlyphMask?
        if let pixels = PlatformImage(image).pixels {
            mask = UniqueGiftGlyphMask(width: image.width, height: image.height, premultipliedRGBA: pixels.premultipliedRGBA)
        } else {
            let width = image.width, height = image.height
            var drawing = LoomPictureDrawing(size: CGSize(width: width, height: height), space: UniqueGiftBackgroundKey.renderSpace(nil))
            drawing.draw(image, in: drawing.bounds)
            var alpha: [UInt8] = []
            _ = drawing.image { pixels, w, h, bpr in
                alpha.reserveCapacity(w * h)
                for y in 0 ..< h {
                    for x in 0 ..< w {
                        alpha.append(pixels[y * bpr + x * 4 + 3])
                    }
                }
            }
            mask = UniqueGiftGlyphMask(width: width, height: height, alpha: alpha)
        }
        guard let mask, let template = mask.whitePixels.image(in: UniqueGiftBackgroundKey.renderSpace(nil)) else { return nil }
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

public typealias UniqueGiftGlyphCache = UniqueGiftGlyphStore<UniqueGiftGlyph>
public typealias UniqueGiftBackgroundKey = UniqueGiftBackgroundRequest<LoomColorSpace>
public typealias UniqueGiftBackgroundCache = UniqueGiftImageCache<UniqueGiftBackgroundKey, LoomPixelImage>

extension MemoryCache where Key == UniqueGiftBackgroundKey, Value == LoomPixelImage {
    public static let shared = UniqueGiftBackgroundCache(costLimit: 16 * 1024 * 1024, idleTimeout: 5.0 * 60.0, unusedIdleTimeout: 60.0, isHeld: isHeldElsewhere, sweepInterval: 30.0, queue: DispatchQueue(label: "org.telegram.uniqueGiftBackgroundCache.sweep", qos: .utility))

    func image(for key: UniqueGiftBackgroundKey, glyph: UniqueGiftGlyph?) -> LoomPixelImage? {
        background(for: key, byteCost: { $0.bytesPerRow * $0.height }) { key.render(glyph: glyph) }
    }
}

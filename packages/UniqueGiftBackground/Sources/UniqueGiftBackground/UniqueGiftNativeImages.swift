import Foundation
import LoomCore
import LoomUI
import PlatformMac
import PlatformServices
import UniqueGiftRenderer

public typealias UniqueGiftGlyphCache = UniqueGiftGlyphStore<UniqueGiftGlyph>
public typealias UniqueGiftBackgroundKey = UniqueGiftBackgroundRequest<LoomColorSpace>
public typealias UniqueGiftBackgroundCache = UniqueGiftImageCache<UniqueGiftBackgroundKey, LoomPixelImage>

public final class UniqueGiftGlyph {
    public let mask: UniqueGiftGlyphMask
    private let lock = NSLock()
    private lazy var builtTemplate = mask.whitePixels.image(in: LoomRasterSpace.sRGB)

    public init?(image: LoomPixelImage) {
        guard let pixels = PlatformImage(image).pixels, let mask = UniqueGiftGlyphMask(width: image.width, height: image.height, premultipliedRGBA: pixels.premultipliedRGBA) else { return nil }
        self.mask = mask
    }

    public var template: LoomPixelImage? {
        lock.lock()
        defer { lock.unlock() }
        return builtTemplate
    }
}

extension UniqueGiftPixels {
    func image(in space: LoomColorSpace) -> LoomPixelImage? {
        LoomBitmap.image(bgra, width: width, height: height, bytesPerRow: bytesPerRow, space: space)
    }
}

extension UniqueGiftBackgroundRequest where Space == LoomColorSpace {
    static func renderSpace(_ target: LoomColorSpace?) -> LoomColorSpace {
        guard let target, target.model == .rgb, target.supportsOutput else { return LoomRasterSpace.sRGB }
        return target
    }

    public func render(glyph: UniqueGiftGlyphMask?, placeholder: Bool = false) -> LoomPixelImage? {
        UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: glyph, scale: scale, placeholder: placeholder, convert: converted)?.image(in: colorSpace)
    }

    private func converted(_ color: SIMD3<Double>) -> SIMD3<Double> {
        guard colorSpace != LoomRasterSpace.sRGB,
              let native = PlatformColor(red: CGFloat(color.x), green: CGFloat(color.y), blue: CGFloat(color.z)).cgColor.converted(to: colorSpace, intent: .defaultIntent, options: nil),
              let parts = native.components, parts.count == 4 else { return color }
        return SIMD3(Double(parts[0]), Double(parts[1]), Double(parts[2])).clamped(lowerBound: SIMD3(), upperBound: SIMD3(repeating: 1))
    }
}

extension UniqueGiftImageCache where Key == UniqueGiftBackgroundKey, Image == LoomPixelImage {
    public static let shared = UniqueGiftBackgroundCache(costLimit: 16 * 1024 * 1024, idleTimeout: 5.0 * 60.0, unusedIdleTimeout: 60.0, sweepInterval: 30.0, queue: DispatchQueue(label: "org.telegram.uniqueGiftBackgroundCache.sweep", qos: .utility))

    func image(for key: UniqueGiftBackgroundKey, glyph: UniqueGiftGlyphMask?) -> LoomPixelImage? {
        background(for: key, byteCost: { $0.bytesPerRow * $0.height }) { key.render(glyph: glyph) }
    }
}

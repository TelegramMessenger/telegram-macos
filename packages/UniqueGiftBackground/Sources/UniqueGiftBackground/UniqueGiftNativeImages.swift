import Foundation
import LoomCore
import LoomUI
import PlatformServices
import UniqueGiftRenderer
#if os(macOS)
import PlatformGiftMac

public typealias UniqueGiftGlyph = MacGiftGlyph

enum UniqueGiftDisplay {
    static var rasterSpace: LoomColorSpace? { LoomImageLoad.rasterSpace }
    static var shownImage: LoomPixelImage? { LoomImageLoad.shownImage }
    static var windowSpace: LoomColorSpace? {
        (Platform.current.application.activeWindowColorSpace ?? Platform.current.screens.main?.colorSpace)?.cgColorSpace
    }
}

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
        let alpha = (0 ..< image.width * image.height).map { image.pixels[$0 / image.width * image.bytesPerRow + $0 % image.width * 4 + 3] }
        guard let mask = UniqueGiftGlyphMask(width: image.width, height: image.height, alpha: alpha), let template = mask.whitePixels.image else { return nil }
        (self.mask, self.template) = (mask, template)
    }
}

enum UniqueGiftDisplay {
    static let rasterSpace: LoomColorSpace? = nil
    static let shownImage: LoomPixelImage? = nil
    static let windowSpace: LoomColorSpace? = nil
}

extension UniqueGiftPixels {
    var image: LoomPixelImage? { LoomPixelImage(width: width, height: height, bytesPerRow: bytesPerRow, pixels: bgra) }
}

extension UniqueGiftBackgroundRequest where Space == LoomColorSpace {
    static func renderSpace(_ target: LoomColorSpace?) -> LoomColorSpace { LoomRasterSpace.sRGB }

    public func render(glyph: UniqueGiftGlyph?, placeholder: Bool = false) -> LoomPixelImage? {
        UniqueGiftBackgroundRenderer.render(geometry: geometry, colors: colors, glyph: glyph?.mask, scale: scale, placeholder: placeholder)?.image
    }
}
#endif

public typealias UniqueGiftGlyphCache = UniqueGiftGlyphStore<UniqueGiftGlyph>
public typealias UniqueGiftBackgroundKey = UniqueGiftBackgroundRequest<LoomColorSpace>
public typealias UniqueGiftBackgroundCache = UniqueGiftImageCache<UniqueGiftBackgroundKey, LoomPixelImage>

extension UniqueGiftImageCache where Key == UniqueGiftBackgroundKey, Image == LoomPixelImage {
    public static let shared = UniqueGiftBackgroundCache(costLimit: 16 * 1024 * 1024, idleTimeout: 5.0 * 60.0, unusedIdleTimeout: 60.0, sweepInterval: 30.0, queue: DispatchQueue(label: "org.telegram.uniqueGiftBackgroundCache.sweep", qos: .utility))

    func image(for key: UniqueGiftBackgroundKey, glyph: UniqueGiftGlyph?) -> LoomPixelImage? {
        background(for: key, byteCost: { $0.bytesPerRow * $0.height }) { key.render(glyph: glyph) }
    }
}

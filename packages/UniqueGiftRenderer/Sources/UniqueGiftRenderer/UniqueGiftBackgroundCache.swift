import Foundation
import CoreGraphics

public typealias UniqueGiftGlyphCache = UniqueGiftGlyphStore<UniqueGiftGlyph>

public struct UniqueGiftBackgroundKey: Hashable {
    public let geometry: UniqueGiftBackgroundGeometry
    public let colors: UniqueGiftColors
    public let glyphId: Int64?
    public let scale: CGFloat
    public let colorSpace: CGColorSpace

    public init(geometry: UniqueGiftBackgroundGeometry, colors: UniqueGiftColors, glyphId: Int64?, scale: CGFloat, colorSpace: CGColorSpace = UniqueGiftBackgroundRenderer.colorSpace) {
        self.geometry = geometry
        self.colors = colors
        self.glyphId = glyphId
        self.scale = scale
        self.colorSpace = UniqueGiftBackgroundRenderer.renderColorSpace(colorSpace)
    }

    var withoutGlyph: UniqueGiftBackgroundKey {
        return UniqueGiftBackgroundKey(geometry: self.geometry, colors: self.colors, glyphId: nil, scale: self.scale, colorSpace: self.colorSpace)
    }
}

public final class UniqueGiftBackgroundCache {
    public static let shared = UniqueGiftBackgroundCache(byteLimit: 16 * 1024 * 1024, idleTimeout: 5.0 * 60.0, unusedIdleTimeout: 60.0, sweepInterval: 30.0)

    private typealias Storage = UniqueGiftImageCache<UniqueGiftBackgroundKey, CGImage>
    private typealias Entry = Storage.Entry
    private let storage: Storage

    public init(byteLimit: Int, idleTimeout: TimeInterval = .infinity, unusedIdleTimeout: TimeInterval = .infinity, sweepInterval: TimeInterval = 60.0) {
        let queue = DispatchQueue(label: "org.telegram.uniqueGiftBackgroundCache.sweep", qos: .utility)
        self.storage = Storage(costLimit: byteLimit, idleTimeout: idleTimeout, unusedIdleTimeout: unusedIdleTimeout, sweepInterval: sweepInterval, queue: queue, clock: CFAbsoluteTimeGetCurrent, isSolelyOwned: Self.isSolelyOwned)
    }

    var byteCount: Int {
        return self.storage.totalCost
    }

    public func cachedImage(for key: UniqueGiftBackgroundKey) -> CGImage? {
        return self.storage.cachedImage(for: key)
    }

    public func image(for key: UniqueGiftBackgroundKey, glyph: CGImage?) -> CGImage? {
        if let image = self.cachedImage(for: key) {
            return image
        }
        guard let image = UniqueGiftBackgroundRenderer.makeImage(geometry: key.geometry, colors: key.colors, glyph: glyph, scale: key.scale, colorSpace: key.colorSpace) else {
            return nil
        }
        self.store(image, for: key)
        return image
    }

    public func store(_ image: CGImage, for key: UniqueGiftBackgroundKey) {
        let bytes = image.bytesPerRow * image.height
        self.storage.store(image, for: key, cost: bytes, replacing: key.glyphId == nil ? nil : key.withoutGlyph)
    }

    public func removeAll() {
        self.storage.removeAll()
    }

    func sweepIdleEntries(now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) {
        self.storage.sweepIdleEntries(now: now)
    }

    @inline(never)
    private static func retainCount(_ entries: [UniqueGiftBackgroundKey: Entry], _ key: UniqueGiftBackgroundKey) -> Int {
        guard let image = entries[key]?.image else {
            return Int.max
        }
        return CFGetRetainCount(image)
    }

    private static func isSolelyOwned(_ entries: [UniqueGiftBackgroundKey: Entry], _ key: UniqueGiftBackgroundKey) -> Bool {
        return retainCount(entries, key) <= soleOwnerRetainCount
    }

    private static let probeKey = UniqueGiftBackgroundKey(geometry: .item(size: CGSize(width: 1.0, height: 1.0), giftCenterY: 0.0, cornerRadius: 0.0), colors: UniqueGiftColors(centerRGB: 0, edgeRGB: 0, patternRGB: 0), glyphId: nil, scale: 1.0)

    static let soleOwnerRetainCount: Int = {
        let entries = probeEntries()
        return entries.isEmpty ? 0 : retainCount(entries, probeKey)
    }()

    @inline(never)
    private static func probeEntries() -> [UniqueGiftBackgroundKey: Entry] {
        guard let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue), let image = context.makeImage() else {
            return [:]
        }
        return [probeKey: Entry(image: image, cost: 0, lastUse: 0, lastUseTime: 0)]
    }
}

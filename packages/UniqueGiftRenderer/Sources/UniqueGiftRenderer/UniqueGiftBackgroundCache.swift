import Foundation
import CoreGraphics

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

    private struct Entry {
        let image: CGImage
        let bytes: Int
        var lastUse: UInt64
        var lastUseTime: CFAbsoluteTime
    }

    private let byteLimit: Int
    private let idleTimeout: TimeInterval
    private let unusedIdleTimeout: TimeInterval
    private let sweepInterval: TimeInterval
    private let lock = NSLock()
    private var entries: [UniqueGiftBackgroundKey: Entry] = [:]
    private var totalBytes = 0
    private var clock: UInt64 = 0
    private var sweepTimer: DispatchSourceTimer?
    private let sweepQueue = DispatchQueue(label: "org.telegram.uniqueGiftBackgroundCache.sweep", qos: .utility)

    public init(byteLimit: Int, idleTimeout: TimeInterval = .infinity, unusedIdleTimeout: TimeInterval = .infinity, sweepInterval: TimeInterval = 60.0) {
        self.byteLimit = byteLimit
        self.idleTimeout = idleTimeout
        self.unusedIdleTimeout = min(unusedIdleTimeout, idleTimeout)
        self.sweepInterval = sweepInterval
    }

    deinit {
        self.sweepTimer?.cancel()
    }

    public var byteCount: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.totalBytes
    }

    public func cachedImage(for key: UniqueGiftBackgroundKey) -> CGImage? {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard var entry = self.entries[key] else {
            return nil
        }
        self.clock += 1
        entry.lastUse = self.clock
        entry.lastUseTime = CFAbsoluteTimeGetCurrent()
        self.entries[key] = entry
        return entry.image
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
        var released: [CGImage] = []
        self.lock.lock()
        if let previous = self.entries[key] {
            self.totalBytes -= previous.bytes
            released.append(previous.image)
        }
        if key.glyphId != nil, let placeholder = self.entries.removeValue(forKey: key.withoutGlyph) {
            self.totalBytes -= placeholder.bytes
            released.append(placeholder.image)
        }
        self.clock += 1
        self.entries[key] = Entry(image: image, bytes: bytes, lastUse: self.clock, lastUseTime: CFAbsoluteTimeGetCurrent())
        self.totalBytes += bytes
        while self.totalBytes > self.byteLimit, self.entries.count > 1, let oldest = self.entries.min(by: { $0.value.lastUse < $1.value.lastUse }) {
            self.entries.removeValue(forKey: oldest.key)
            self.totalBytes -= oldest.value.bytes
            released.append(oldest.value.image)
        }
        self.startSweepTimerIfNeeded()
        self.lock.unlock()
        released.removeAll()
    }

    public func removeAll() {
        self.lock.lock()
        let released = self.entries
        self.entries.removeAll()
        self.totalBytes = 0
        self.stopSweepTimer()
        self.lock.unlock()
        _ = released
    }

    func sweepIdleEntries(now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) {
        var released: [CGImage] = []
        self.lock.lock()
        for key in Array(self.entries.keys) {
            guard let lastUseTime = self.entries[key]?.lastUseTime else {
                continue
            }
            let idle = now - lastUseTime
            guard idle >= self.idleTimeout || (idle >= self.unusedIdleTimeout && UniqueGiftBackgroundCache.isSolelyOwned(self.entries, key)) else {
                continue
            }
            if let entry = self.entries.removeValue(forKey: key) {
                self.totalBytes -= entry.bytes
                released.append(entry.image)
            }
        }
        if self.entries.isEmpty {
            self.stopSweepTimer()
        }
        self.lock.unlock()
        released.removeAll()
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
        return [probeKey: Entry(image: image, bytes: 0, lastUse: 0, lastUseTime: 0)]
    }

    private func startSweepTimerIfNeeded() {
        guard self.sweepTimer == nil, self.unusedIdleTimeout.isFinite else {
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: self.sweepQueue)
        timer.schedule(deadline: .now() + self.sweepInterval, repeating: self.sweepInterval, leeway: .milliseconds(Int(self.sweepInterval * 100.0)))
        timer.setEventHandler { [weak self] in
            self?.sweepIdleEntries()
        }
        timer.resume()
        self.sweepTimer = timer
    }

    private func stopSweepTimer() {
        self.sweepTimer?.cancel()
        self.sweepTimer = nil
    }
}

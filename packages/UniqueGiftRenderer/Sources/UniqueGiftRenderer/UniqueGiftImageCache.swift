import Foundation
import PlatformServices

public typealias UniqueGiftGlyphStore<Glyph> = MemoryCache<Int64, Glyph>
public typealias UniqueGiftImageCache = MemoryCache

extension MemoryCache {
    public convenience init(costLimit: Int = .max, capacity: Int = .max, idleTimeout: TimeInterval = .infinity, unusedIdleTimeout: TimeInterval = .infinity, isHeld: ((inout Value?) -> Bool)? = nil, sweepInterval: TimeInterval = 60.0, queue: DispatchQueue = .main, clock: @escaping () -> TimeInterval = { Date.timeIntervalSinceReferenceDate }) {
        self.init(maximumCost: costLimit, maximumCount: capacity, idleTimeout: idleTimeout, unusedTimeout: unusedIdleTimeout, isHeld: isHeld, expiresOnUse: false, keepsOversized: true,
                  sweepInterval: sweepInterval, sweepLeeway: .milliseconds(Int(min(5000, sweepInterval * 100.0))), sweepQueue: queue, clock: clock)
    }
}

public func isHeldElsewhere<Image: AnyObject>(_ image: inout Image?) -> Bool {
    let reference = { [weak image = image] in image }
    image = nil
    image = reference()
    return image != nil
}

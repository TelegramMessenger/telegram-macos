import Foundation
import LoomGeometry

package struct DustGrid {
    package let columns: Int
    package let rows: Int
    package let block: CGFloat
    package var count: Int { columns * rows }
    package var resolution: SIMD2<UInt32> { SIMD2(UInt32(columns), UInt32(rows)) }

    package init?(size: CGSize, block: CGFloat, limit: Int) {
        guard size.width > 0, size.height > 0, size.width <= 65536, size.height <= 65536,
              block.isFinite, block > 0, limit > 0 else { return nil }
        let base = max(1, block)
        let budget = min(limit, 4_194_304)
        func dimensions(_ step: Int) -> (Int, Int) {
            let span = base + CGFloat(step)
            return (max(1, Int(ceil(size.width / span))), max(1, Int(ceil(size.height / span))))
        }
        var lower = 0, upper = 0
        let first = dimensions(0)
        if first.0 * first.1 > budget {
            upper = Int(ceil(max(size.width, size.height)))
            while lower < upper {
                let mid = (lower + upper) / 2
                let (x, y) = dimensions(mid)
                if x * y > budget { lower = mid + 1 } else { upper = mid }
            }
        }
        (columns, rows) = dimensions(lower)
        self.block = base + CGFloat(lower)
    }
}

package struct DustAllocation {
    package static let capacity = 4_194_304
    package static let groupWidth = 32
    package let resolution: SIMD2<UInt32>
    package let count: Int
    package var groups: Int { (count + Self.groupWidth - 1) / Self.groupWidth }
    package var slots: Int { groups * Self.groupWidth }
    package var bytes: Int { slots * 5 * MemoryLayout<Float>.stride }

    package init?(size: CGSize, available: Int) {
        guard size.width >= 1, size.height >= 1, size.width <= 16384, size.height <= 16384 else { return nil }
        resolution = SIMD2(UInt32(size.width), UInt32(size.height))
        count = Int(resolution.x) * Int(resolution.y)
        guard slots <= min(available, Self.capacity) else { return nil }
    }
}

package struct DustClock {
    private var last: Double?

    package init() {}

    package mutating func step(now: Double, fallback: Double) -> Double {
        let delta = now - (last ?? now)
        last = now.isFinite ? now : nil
        if delta > 0.001 && delta < 0.2 { return delta }
        return fallback.isFinite ? min(0.2, max(0, fallback)) : 0
    }

    package static func fade(elapsed: Double, particles: Bool) -> Double {
        guard elapsed.isFinite else { return 0 }
        return max(0, 1 - max(0, elapsed) / (particles ? 0.78 : 0.2))
    }
}

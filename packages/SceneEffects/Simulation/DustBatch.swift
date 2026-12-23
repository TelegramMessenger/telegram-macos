import Foundation
import LoomGeometry

package struct DustBatch<Resource> {
    package struct Item {
        package let frame: CGRect
        package let allocation: DustAllocation
        package let resource: Resource
        package fileprivate(set) var phase: Float = 0.35
    }

    package private(set) var items: [Item] = []
    private var clock = DustClock()
    private var pendingStep: Float = 0.04

    package init() {}

    package mutating func add(frame: CGRect, reduced: Bool, resource: () -> Resource?) -> Bool {
        guard !reduced, items.count < 128, frame.origin.x.isFinite, frame.origin.y.isFinite else { return false }
        let remaining = items.reduce(DustAllocation.capacity) { $0 - $1.allocation.slots }
        guard let allocation = DustAllocation(size: frame.size, available: remaining), let value = resource() else { return false }
        items.append(Item(frame: frame, allocation: allocation, resource: value))
        return true
    }

    package mutating func advance(now: Double, fallback: Double, speed: Float, reduced: Bool) -> Bool {
        guard !items.isEmpty else { return false }
        let elapsed = Float(clock.step(now: now, fallback: fallback))
        pendingStep = 2 * elapsed
        if reduced || !speed.isFinite || speed < 0 {
            items.removeAll()
        } else {
            for i in items.indices { items[i].phase += elapsed * speed }
            items.removeAll { $0.phase >= 3 }
        }
        return items.isEmpty
    }

    package mutating func pause() { clock = DustClock() }

    package mutating func takeStep() -> Float {
        defer { pendingStep = 0 }
        return pendingStep
    }
}

package struct DustSurface {
    private let size: CGSize
    package let width: Int
    package let height: Int

    package init?(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        self.size = size
        let scale = min(3, 8192 / size.width, 16384 / size.height)
        width = max(1, Int(size.width * scale))
        height = max(1, Int(size.height * scale))
    }

    package func rect(for frame: CGRect, in target: CGRect) -> SIMD4<Float>? {
        let x = target.minX + frame.minX / size.width * target.width
        let y = target.minY + (size.height - frame.maxY) / size.height * target.height
        let result = SIMD4(Float(x), Float(y), Float(frame.width / size.width * target.width), Float(frame.height / size.height * target.height))
        guard result.x.isFinite, result.y.isFinite, result.z.isFinite, result.w.isFinite else { return nil }
        return result
    }
}

import BoundedMemory
import Foundation
import IOSurface
import PlatformServices

final class CrashBoard {
    static let crashed: UInt32 = 2
    private static let running: UInt32 = 1
    private static let slots = IsolatedHelper.concurrentRequestCeiling
    private static let wordBytes = 4
    let surface: IOSurface
    private let states: [BoardWord]
    private let requests: [BoardWord]
    private let lock = NSLock()
    private var free = Array(0..<slots)

    convenience init?() {
        guard let surface = IOSurface(properties: [.width: Self.slots, .height: 2, .bytesPerElement: Self.wordBytes, .bytesPerRow: Self.slots * Self.wordBytes]),
              SurfaceBytes.zero(surface) else { return nil }
        self.init(surface)
    }

    init?(_ surface: IOSurface) {
        self.surface = surface
        states = (0..<Self.slots).compactMap { BoardWord(surface, offset: $0 * Self.wordBytes) }
        requests = (Self.slots..<2 * Self.slots).compactMap { BoardWord(surface, offset: $0 * Self.wordBytes) }
        guard states.count == Self.slots, requests.count == Self.slots else { return nil }
    }

    var culprits: [UInt64] { zip(states, requests).filter { $0.0.value == Self.crashed }.map { UInt64($0.1.value) } }

    func track<T>(_ request: UInt64, _ work: () -> T) -> T {
        guard let slot = lock.withLock({ free.popLast() }) else { return work() }
        requests[slot].value = UInt32(truncatingIfNeeded: request)
        states[slot].value = Self.running
        defer {
            states[slot].value = 0
            lock.withLock { free.append(slot) }
        }
        return states[slot].withCrashMarker(work)
    }
}

import Foundation
import LoomGeometry
import TelegramRust

public struct BurstSimulation {
    public enum Effect { case confetti, strike }

    public struct Particle: Equatable {
        public let sprite: Int
        public let size: CGSize
        public let mass: Float
        public let spin: Float
        public var position: CGPoint
        public var velocity: SIMD2<Float>
        public var rotation: Float = 0
        public var scale: CGFloat = 1
        public var opacity: Float = 1
    }

    private final class Handle {
        let id: UInt64
        init(_ id: UInt64) { self.id = id }
        deinit { _ = loom_bridge_free(id) }
    }

    private var handle: Handle
    private var status: SIMD4<UInt32>
    private var count: Int { Int(status[2]) }
    public var hidden: Bool { status[1] != 0 }
    public var firstStep: Double? { status[3] != 0 ? 1.0 / 60 : nil }

    public var particles: [Particle] {
        guard !hidden, count > 0 else { return [] }
        var result: [Particle] = []
        result.reserveCapacity(count)
        forEachParticle { result.append($1) }
        return result
    }

    @inline(__always)
    package func forEachParticle(_ visit: (Int, Particle) -> Void) {
        guard !hidden, count > 0 else { return }
        var raw = [UInt64](repeating: 0, count: count * 9)
        var empty: UInt8 = 0
        guard telegram_particles_burst_read(handle.id, &empty, 0, &raw, count * 72) == TELEGRAM_RUST_DONE else { return }
        for index in 0 ..< count {
            let base = index * 9
            let w5 = raw[base + 5], w6 = raw[base + 6], w7 = raw[base + 7], w8 = raw[base + 8]
            visit(index, Particle(
                sprite: Int(UInt32(truncatingIfNeeded: w5)),
                size: CGSize(width: CGFloat(Double(bitPattern: raw[base])), height: CGFloat(Double(bitPattern: raw[base + 1]))),
                mass: Float(bitPattern: UInt32(truncatingIfNeeded: w5 >> 32)),
                spin: Float(bitPattern: UInt32(truncatingIfNeeded: w6)),
                position: CGPoint(x: CGFloat(Double(bitPattern: raw[base + 2])), y: CGFloat(Double(bitPattern: raw[base + 3]))),
                velocity: SIMD2(Float(bitPattern: UInt32(truncatingIfNeeded: w6 >> 32)), Float(bitPattern: UInt32(truncatingIfNeeded: w7))),
                rotation: Float(bitPattern: UInt32(truncatingIfNeeded: w7 >> 32)),
                scale: CGFloat(Double(bitPattern: raw[base + 4])),
                opacity: Float(bitPattern: UInt32(truncatingIfNeeded: w8))
            ))
        }
    }

    public init(_ effect: Effect, size: CGSize, stars: Bool = false, reduceMotion: Bool, seed: UInt64) {
        let flags: UInt64 = (effect == .strike ? 1 : 0) | (stars ? 2 : 0) | (reduceMotion ? 4 : 0)
        var args = SIMD4<UInt64>(flags, Double(size.width).bitPattern, Double(size.height).bitPattern, seed)
        let answer = telegram_particles_burst_open(0, &args, 32)
        handle = Handle(answer.object ?? 0)
        status = SIMD4(0, UInt32(answer.length & 1), UInt32(answer.length >> 2), UInt32((answer.length >> 1) & 1))
    }

    public mutating func advance(_ duration: Double, reduceMotion: Bool) -> Bool {
        if !isKnownUniquelyReferenced(&handle) {
            var empty: UInt8 = 0
            guard let copy = telegram_particles_burst_open(handle.id, &empty, 0).object else { return true }
            handle = Handle(copy)
        }
        var args = SIMD2<UInt64>(duration.bitPattern, reduceMotion ? 1 : 0)
        var next = SIMD4<UInt32>()
        guard telegram_particles_burst_advance(handle.id, &args, 16, &next, 16) == TELEGRAM_RUST_DONE else { return true }
        status = next
        return status[0] != 0
    }

    static func appearance(time: Float) -> CGFloat {
        let duration: Float = 0.1
        guard time < duration else { return 1 }
        let eased = ReactionBurstPattern.timingValue(CGFloat(max(0, time) / duration), (0.42, 0, 0.58, 1))
        return 0.1 + 0.9 * eased
    }
}

import Foundation
import ChatHistoryPosition

public struct PositionFuzzRNG {
    public private(set) var state: UInt64

    public init(seed: UInt64) {
        state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0x1234_5678
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func int(_ r: Range<Int>) -> Int {
        r.isEmpty ? r.lowerBound : r.lowerBound + Int(next() % UInt64(r.count))
    }

    public mutating func int(_ r: ClosedRange<Int>) -> Int {
        int(r.lowerBound..<(r.upperBound + 1))
    }

    public mutating func px(_ r: ClosedRange<Px>) -> Px {
        r.lowerBound + Px(next() % UInt64(r.upperBound - r.lowerBound + 1))
    }

    public mutating func unit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }

    public mutating func chance(_ p: Double) -> Bool {
        unit() < p
    }

    public mutating func pick<T>(_ a: [T]) -> T {
        a[int(0..<a.count)]
    }
}

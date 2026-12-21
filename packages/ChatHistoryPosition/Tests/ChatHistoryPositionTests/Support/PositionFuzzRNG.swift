import Foundation
import ChatHistoryPosition

struct PositionFuzzRNG {
    private(set) var state: UInt64

    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0x1234_5678 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func int(_ r: Range<Int>) -> Int {
        r.isEmpty ? r.lowerBound : r.lowerBound + Int(next() % UInt64(r.count))
    }

    mutating func int(_ r: ClosedRange<Int>) -> Int { int(r.lowerBound..<(r.upperBound + 1)) }
    mutating func px(_ r: ClosedRange<Px>) -> Px { r.lowerBound + Px(next() % UInt64(r.upperBound - r.lowerBound + 1)) }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func chance(_ p: Double) -> Bool { unit() < p }
    mutating func pick<T>(_ a: [T]) -> T { a[int(0..<a.count)] }
}

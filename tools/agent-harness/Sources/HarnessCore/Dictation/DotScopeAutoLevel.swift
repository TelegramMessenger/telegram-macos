import Foundation

public struct DotScopeAutoLevel: Equatable {
    static let minSpan: Float = 16
    static let range: Float = 24
    static let roomMargin: Float = 5
    static let attack: Float = 0.04
    static let roomFall: Float = 0.3
    static let roomRise: Float = 6

    public private(set) var peak: Float = -30
    public private(set) var room: Float = -55

    public init() {}

    public mutating func step(_ loudness: Float, _ h: Float, release: Float, noiseFloor: Float) -> Float {
        let db = max(loudness, -120)
        func follow(_ value: inout Float, _ target: Float, _ time: Float) {
            value += (target - value) * (1 - exp(-h / max(time, 1e-3)))
        }
        let roomTime = db < room ? Self.roomFall : Self.roomRise
        follow(&room, db, roomTime)
        let lowest = max(room, noiseFloor) + Self.minSpan
        if db > peak {
            follow(&peak, db, Self.attack)
        } else {
            follow(&peak, lowest, release)
        }
        peak = max(peak, lowest)
        return level(db, noiseFloor: noiseFloor)
    }

    public func level(_ loudness: Float, noiseFloor: Float) -> Float {
        let low = max(max(room, noiseFloor) + Self.roomMargin, peak - Self.range)
        return min(max((loudness - low) / max(peak - low, 1), 0), 1)
    }
}

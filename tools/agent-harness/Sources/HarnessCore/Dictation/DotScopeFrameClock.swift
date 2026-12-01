import Foundation

public struct DotScopeFrameClock: Equatable {
    public static let shortest = 1.0 / 240.0
    public static let longest = 1.0 / 20.0

    var previous: Double?

    public init() {}

    public mutating func reset() {
        previous = nil
    }

    public mutating func tick(timestamp: Double, targetTimestamp: Double) -> Double {
        let delta = targetTimestamp - (previous ?? timestamp)
        previous = targetTimestamp
        return min(max(delta, Self.shortest), Self.longest)
    }
}

import Foundation

public enum VMMemoryReclaim {
    public struct Settings: Equatable, Sendable {
        public var tick: TimeInterval
        public var idle: TimeInterval
        public var interval: TimeInterval
        public var hold: TimeInterval
        public var marginMB: UInt64
        public var floorMB: UInt64
        public var minimumGainMB: UInt64

        public init(tick: TimeInterval = 60, idle: TimeInterval = 600, interval: TimeInterval = 1800, hold: TimeInterval = 20, marginMB: UInt64 = 512, floorMB: UInt64 = 1024, minimumGainMB: UInt64 = 256) {
            self.tick = tick
            self.idle = idle
            self.interval = interval
            self.hold = hold
            self.marginMB = marginMB
            self.floorMB = floorMB
            self.minimumGainMB = minimumGainMB
        }

        public static let standard = Settings()
    }

    public static func shouldReclaim(idleFor: TimeInterval, sinceLast: TimeInterval?, settings: Settings = .standard) -> Bool {
        guard idleFor >= settings.idle else {
            return false
        }
        return sinceLast.map { $0 >= settings.interval } ?? true
    }

    public static func floor(configuredMB: UInt64, settings: Settings = .standard) -> UInt64 {
        return max(settings.floorMB, configuredMB / 4)
    }

    public static func target(configuredMB: UInt64, availableMB: UInt64, settings: Settings = .standard) -> UInt64? {
        let lowest = floor(configuredMB: configuredMB, settings: settings)
        guard configuredMB > lowest, availableMB > settings.marginMB else {
            return nil
        }
        let reclaimable = min(availableMB - settings.marginMB, configuredMB)
        let target = max(lowest, configuredMB - reclaimable)
        guard configuredMB - target >= settings.minimumGainMB else {
            return nil
        }
        return target
    }
}

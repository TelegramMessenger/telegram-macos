import Foundation

public struct PlatformBattery: Equatable {
    public static let absent = PlatformBattery()

    public let percent: Int?

    private init() { percent = nil }

    public init?(percent: Double) {
        guard (0...100).contains(percent) else { return nil }
        self.percent = Int(percent.rounded(.up))
    }

    public static func ignoringRisesOfOnePercent(_ handler: @escaping (PlatformBattery) -> Void) -> (PlatformBattery) -> Void {
        let lock = NSLock()
        var reported: PlatformBattery?
        return { battery in
            let isNews: Bool = lock.withLock {
                if battery == reported { return false }
                if let percent = battery.percent, let last = reported?.percent, percent == last + 1 { return false }
                reported = battery
                return true
            }
            if isNews { handler(battery) }
        }
    }
}

public protocol PlatformPower: AnyObject {
    func observeBattery(on queue: DispatchQueue, _ handler: @escaping (PlatformBattery) -> Void) -> PlatformObservation
}

final class UnknownPower: PlatformPower {
    func observeBattery(on queue: DispatchQueue, _ handler: @escaping (PlatformBattery) -> Void) -> PlatformObservation {
        PlatformBlockObservation {}
    }
}

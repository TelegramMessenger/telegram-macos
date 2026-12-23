import Foundation

public struct PlatformBattery: Equatable {
    public static let absent = PlatformBattery()

    public let percent: Int?

    private init() { percent = nil }

    public init?(percent: Double) {
        guard (0...100).contains(percent) else { return nil }
        self.percent = Int(percent.rounded(.up))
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

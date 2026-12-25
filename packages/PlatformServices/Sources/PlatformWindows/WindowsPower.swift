import Foundation
import PlatformServices

public struct WindowsPowerStatus: Equatable {
    public static let noSystemBattery: UInt8 = 128
    public static let unknown: UInt8 = 255

    public let batteryFlag: UInt8
    public let batteryLifePercent: UInt8

    public init(batteryFlag: UInt8, batteryLifePercent: UInt8) {
        self.batteryFlag = batteryFlag
        self.batteryLifePercent = batteryLifePercent
    }

    var battery: PlatformBattery? {
        guard batteryFlag != Self.unknown else { return nil }
        return batteryFlag & Self.noSystemBattery == 0 ? PlatformBattery(percent: Double(batteryLifePercent)) : .absent
    }
}

public protocol WindowsPowerSource: AnyObject {
    func currentPowerStatus() -> WindowsPowerStatus?
    func observePowerChanges(_ handler: @escaping () -> Void) -> PlatformObservation
}

public final class WindowsPower: PlatformPower {
    private let source: WindowsPowerSource

    public init(source: WindowsPowerSource) { self.source = source }

    public func observeBattery(on queue: DispatchQueue, _ handler: @escaping (PlatformBattery) -> Void) -> PlatformObservation {
        PlatformWatch.observeOnQueue(on: queue, read: { [source] in source.currentPowerStatus()?.battery },
                                     follow: source.observePowerChanges, PlatformBattery.ignoringRisesOfOnePercent(handler))
    }
}

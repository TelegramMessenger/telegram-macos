import Foundation
import PlatformServices

public struct UPowerDisplayDevice: Equatable {
    public let isPresent: Bool
    public let percentage: Double

    public init(isPresent: Bool, percentage: Double) {
        self.isPresent = isPresent
        self.percentage = percentage
    }

    var battery: PlatformBattery? {
        guard isPresent else { return .absent }
        let percent = (percentage * 100).rounded() / 100
        return percent > 0 ? PlatformBattery(percent: percent) : nil
    }
}

public protocol UPowerBus: AnyObject {
    func readDisplayDevice(_ reply: @escaping (UPowerDisplayDevice?) -> Void)
    func onDisplayDeviceChange(_ handler: @escaping () -> Void) -> PlatformObservation
    func onServiceStart(_ handler: @escaping () -> Void) -> PlatformObservation
}

public final class LinuxPower: PlatformPower {
    private let bus: UPowerBus

    public init(bus: UPowerBus) { self.bus = bus }

    public func observeBattery(on queue: DispatchQueue, _ handler: @escaping (PlatformBattery) -> Void) -> PlatformObservation {
        let watch = PlatformWatch(queue: queue, handler: PlatformBattery.ignoringRisesOfOnePercent(handler))
        let read: () -> Void = { [weak watch, bus] in
            watch?.refresh { reply in
                bus.readDisplayDevice { if let battery = $0?.battery { reply(battery) } }
            }
        }
        let changes = bus.onDisplayDeviceChange(read), starts = bus.onServiceStart(read)
        watch.follow(PlatformBlockObservation {
            changes.cancel()
            starts.cancel()
        })
        read()
        return watch
    }
}

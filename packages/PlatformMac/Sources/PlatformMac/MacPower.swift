import Foundation
import IOKit
import PlatformServices

final class MacPower: PlatformPower {
    private let interval: TimeInterval
    private let readLevel: () -> Double?

    init(interval: TimeInterval = 60, readLevel: @escaping () -> Double? = MacPower.batteryLevel) {
        self.interval = interval
        self.readLevel = readLevel
    }

    func observeBattery(on queue: DispatchQueue, _ handler: @escaping (PlatformBattery) -> Void) -> PlatformObservation {
        let watch = PlatformWatch(queue: queue, handler: handler)
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.setEventHandler { [weak watch, readLevel] in
            guard let level = readLevel(), let battery = PlatformBattery(percent: min(level, 100)) else { return }
            watch?.refresh { $0(battery) }
        }
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.resume()
        watch.follow(PlatformBlockObservation(timer.cancel))
        return watch
    }

    private static func batteryLevel() -> Double? {
        let service = IOServiceGetMatchingService(kIOMasterPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        func capacity(_ key: String) -> Double? {
            let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)
            return (value?.takeRetainedValue() as? NSNumber)?.doubleValue
        }
        guard let current = capacity("CurrentCapacity"), let maximum = capacity("MaxCapacity"), maximum > 0 else { return 100 }
        return current / maximum * 100
    }
}

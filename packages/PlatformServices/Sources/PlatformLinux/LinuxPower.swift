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
    private let bus: UPowerBus?

    public init() { bus = nil }

    public init(bus: UPowerBus) { self.bus = bus }

    public func observeBattery(on queue: DispatchQueue, _ handler: @escaping (PlatformBattery) -> Void) -> PlatformObservation {
        let watch = PlatformWatch(queue: queue, handler: PlatformBattery.ignoringRisesOfOnePercent(handler))
        guard let bus else {
            watch.follow(PlatformBlockObservation.repeating(every: 30) { [weak watch] in
                watch?.refresh { reply in
                    if let battery = Self.battery(in: URL(fileURLWithPath: "/sys/class/power_supply")) { reply(battery) }
                }
            })
            return watch
        }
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

    static func battery(in directory: URL) -> PlatformBattery? {
        guard let supplies = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return nil }
        var packs: [[String: Substring]] = []
        for supply in supplies {
            guard let data = try? Data(contentsOf: supply.appendingPathComponent("uevent")) else { return nil }
            var fields: [String: Substring] = [:]
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where line.hasPrefix("POWER_SUPPLY_") {
                let pair = line.dropFirst("POWER_SUPPLY_".count).split(separator: "=", maxSplits: 1)
                if pair.count == 2 { fields[String(pair[0])] = pair[1] }
            }
            guard let type = fields["TYPE"] else { return nil }
            if type == "Battery", fields["SCOPE"] != "Device", fields["PRESENT"] != "0" { packs.append(fields) }
        }
        if packs.isEmpty { return .absent }
        if packs.count == 1, let capacity = packs[0]["CAPACITY"].flatMap({ Double($0) }) {
            return PlatformBattery(percent: capacity)
        }
        var remaining = 0.0, total = 0.0
        for pack in packs {
            func value(_ key: String) -> Double? { pack[key].flatMap({ Double($0) }) }
            func reading(_ threshold: String) -> (String, Double, Double)? {
                for unit in ["ENERGY", "CHARGE"] {
                    if let now = value("\(unit)_NOW"), let full = value("\(unit)_\(threshold)") { return (unit, now, full) }
                }
                return nil
            }
            guard let (unit, now, full) = reading("FULL") ?? reading("FULL_DESIGN") else { return nil }
            let empty = value("\(unit)_EMPTY") ?? value("\(unit)_EMPTY_DESIGN") ?? 0
            guard now >= 0, empty >= 0, full > empty else { return nil }
            let scale: Double
            if unit == "ENERGY" || packs.count == 1 {
                scale = 1
            } else {
                guard let voltage = value("VOLTAGE_MIN_DESIGN"), voltage > 0 else { return nil }
                scale = voltage / 1_000_000
            }
            remaining += (min(max(now, empty), full) - empty) * scale
            total += (full - empty) * scale
        }
        return PlatformBattery(percent: (10_000 * remaining / total).rounded() / 100)
    }
}

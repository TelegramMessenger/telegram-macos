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
    typealias SystemBatteryRead = (@escaping (PlatformBattery?) -> Void) -> Void
    typealias PollSchedule = (@escaping () -> Void) -> PlatformObservation

    private let bus: UPowerBus?
    private let readSystemBattery: SystemBatteryRead
    private let clock: () -> TimeInterval
    private let schedule: PollSchedule

    public convenience init() { self.init(bus: nil, readSystemBattery: Self.readSysfs, clock: { PlatformClock.now }, schedule: Self.poll) }

    public convenience init(bus: UPowerBus) { self.init(bus: bus, readSystemBattery: Self.readSysfs, clock: { PlatformClock.now }, schedule: Self.poll) }

    init(bus: UPowerBus?, readSystemBattery: @escaping SystemBatteryRead, clock: @escaping () -> TimeInterval, schedule: @escaping PollSchedule) {
        self.bus = bus
        self.readSystemBattery = readSystemBattery
        self.clock = clock
        self.schedule = schedule
    }

    private static func readSysfs(_ reply: @escaping (PlatformBattery?) -> Void) {
        DispatchQueue.global(qos: .utility).async { reply(battery(in: URL(fileURLWithPath: "/sys/class/power_supply"))) }
    }

    private static func poll(_ action: @escaping () -> Void) -> PlatformObservation {
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.setEventHandler(handler: action)
        timer.schedule(deadline: .now() + 30, repeating: 30, leeway: .seconds(3))
        timer.resume()
        return PlatformBlockObservation(timer.cancel)
    }

    public func observeBattery(on queue: DispatchQueue, _ handler: @escaping (PlatformBattery) -> Void) -> PlatformObservation {
        let watch = PlatformWatch(queue: queue, handler: PlatformBattery.ignoringRisesOfOnePercent(handler))
        let fallback = UPowerFallback()
        let read: (Bool) -> Void = { [weak watch, bus, readSystemBattery, clock] polling in
            guard let watch else { return }
            guard let bus else {
                watch.refresh { reply in readSystemBattery { if let battery = $0 { reply(battery) } } }
                return
            }
            guard let request = fallback.begin(watch) else { return }
            bus.readDisplayDevice { device in
                switch fallback.source(for: device, request: request.id, at: clock(), polling: polling) {
                case let .native(battery): request.reply(battery)
                case .system: readSystemBattery { if let battery = $0 { request.reply(battery) } }
                case .none: break
                }
            }
        }
        let changes = bus?.onDisplayDeviceChange { read(false) }, starts = bus?.onServiceStart { read(false) }
        let timer = schedule { read(true) }
        watch.follow(PlatformBlockObservation {
            changes?.cancel()
            starts?.cancel()
            timer.cancel()
        })
        read(false)
        return watch
    }

    static func battery(in directory: URL) -> PlatformBattery? {
        guard let supplies = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return nil }
        var packs: [[String: Substring]] = []
        var sawUnreadable = false
        for supply in supplies {
            guard let data = try? Data(contentsOf: supply.appendingPathComponent("uevent")) else {
                sawUnreadable = true
                continue
            }
            var fields: [String: Substring] = [:]
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where line.hasPrefix("POWER_SUPPLY_") {
                let pair = line.dropFirst("POWER_SUPPLY_".count).split(separator: "=", maxSplits: 1)
                if pair.count == 2 { fields[String(pair[0])] = pair[1] }
            }
            guard let type = fields["TYPE"] else {
                sawUnreadable = true
                continue
            }
            if type == "Battery", fields["SCOPE"] != "Device", fields["PRESENT"] != "0" { packs.append(fields) }
        }
        if packs.isEmpty { return sawUnreadable ? nil : .absent }
        if packs.count == 1, let capacity = packs[0]["CAPACITY"].flatMap({ Double($0) }) {
            return PlatformBattery(percent: capacity)
        }
        var remaining = 0.0, total = 0.0
        for pack in packs {
            func value(_ key: String) -> Double? { pack[key].flatMap({ Double($0) }) }
            func minimum(_ unit: String) -> Double { value("\(unit)_EMPTY") ?? value("\(unit)_EMPTY_DESIGN") ?? 0 }
            var estimate: (String, Double, Double)?
            func reading(_ threshold: String) -> (String, Double, Double)? {
                for unit in ["ENERGY", "CHARGE"] {
                    guard let full = value("\(unit)_\(threshold)") else { continue }
                    if let now = value("\(unit)_NOW") { return (unit, now, full) }
                    guard estimate == nil, pack["\(unit)_NOW"] == nil,
                          let percent = value("CAPACITY"), (0...100).contains(percent) else { continue }
                    let empty = minimum(unit)
                    estimate = (unit, empty + (full - empty) * percent / 100, full)
                }
                return nil
            }
            guard let (unit, now, full) = reading("FULL") ?? reading("FULL_DESIGN") ?? estimate else { return nil }
            let empty = minimum(unit)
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

private final class UPowerFallback {
    enum Source { case native(PlatformBattery), system, none }

    private static let grace: TimeInterval = 3
    private let lock = NSLock()
    private var latest: UInt64 = 0
    private var unknownSince: TimeInterval?

    func begin(_ watch: PlatformWatch<PlatformBattery>) -> (id: UInt64, reply: (PlatformBattery) -> Void)? {
        lock.withLock {
            latest &+= 1
            var forward: ((PlatformBattery) -> Void)?
            watch.refresh { forward = $0 }
            return forward.map { (latest, $0) }
        }
    }

    func source(for device: UPowerDisplayDevice?, request: UInt64, at time: TimeInterval, polling: Bool) -> Source {
        lock.withLock {
            guard request == latest else { return .none }
            if let device {
                unknownSince = nil
                return device.battery.map(Source.native) ?? .none
            }
            guard let since = unknownSince else {
                unknownSince = time
                return .none
            }
            return polling && time - since >= Self.grace ? .system : .none
        }
    }
}

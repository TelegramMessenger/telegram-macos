import Foundation
import PlatformServices

public protocol PortalMemoryBus: AnyObject {
    func onLowMemoryWarning(_ handler: @escaping (UInt8) -> Void) -> PlatformObservation
}

public final class LinuxMemoryPressure: PlatformMemoryPressure {
    private let bus: PortalMemoryBus?
    private let files: LinuxMemoryFiles
    private let clock: () -> TimeInterval
    private let schedule: (@escaping () -> Void) -> PlatformObservation

    public init(bus: PortalMemoryBus?, readFile: @escaping (String) -> Data? = { try? Data(contentsOf: URL(fileURLWithPath: $0)) },
                clock: @escaping () -> TimeInterval = { PlatformClock.now },
                schedule: @escaping (@escaping () -> Void) -> PlatformObservation = { PlatformBlockObservation.repeating(every: 10, $0) }) {
        (self.bus, self.files, self.clock, self.schedule) = (bus, LinuxMemoryFiles(read: readFile), clock, schedule)
    }

    public func observe(on queue: DispatchQueue, _ handler: @escaping (PlatformMemoryPressureLevel) -> Void) -> PlatformObservation {
        let shortages = PlatformMemoryShortages(queue: queue, clock: clock, handler: handler)
        let warnings = bus?.onLowMemoryWarning { [weak shortages] value in
            guard value >= 50 else { return }
            shortages?.report(value == .max ? .critical : .warning)
            shortages?.report(nil)
        }
        let readings = schedule { [weak shortages, files] in
            guard let shortages, let stalls = files.stalls else { return }
            shortages.report(stalls.compactMap(\.level).max())
        }
        shortages.follow(PlatformBlockObservation {
            warnings?.cancel()
            readings.cancel()
        })
        return shortages
    }
}

private struct LinuxMemoryStall {
    let some: Double
    let full: Double

    var level: PlatformMemoryPressureLevel? {
        full >= 5 ? .critical : some >= 5 ? .warning : nil
    }
}

private struct LinuxMemoryFiles {
    let read: (String) -> Data?

    var stalls: [LinuxMemoryStall]? {
        let group = self.group
        let system = [stall("/proc/pressure/memory"), group == "/" ? stall("/sys/fs/cgroup/memory.pressure") : nil].compactMap { $0 }
        let app = group.flatMap { $0 == "/" ? nil : stall("/sys/fs/cgroup\($0)/memory.pressure") }
        guard app != nil || !system.isEmpty else { return nil }
        return (isMostlyAvailable ? [] : system) + [app].compactMap { $0 }
    }

    private var group: String? {
        guard let line = lines("/proc/self/cgroup").first(where: { $0.hasPrefix("0::/") }) else { return nil }
        let path = line.dropFirst(3)
        return path.split(separator: "/").contains("..") ? nil : String(path)
    }

    private var isMostlyAvailable: Bool {
        var kilobytes: [Substring: Double] = [:]
        for words in lines("/proc/meminfo").map({ $0.split(separator: " ") }) where words.count > 1 { kilobytes[words[0]] = Double(words[1]) }
        guard let total = kilobytes["MemTotal:"], let available = kilobytes["MemAvailable:"] else { return false }
        return available > total / 2
    }

    private func stall(_ path: String) -> LinuxMemoryStall? {
        var shares: [Substring: Double] = [:]
        for words in lines(path).map({ $0.split(separator: " ") }) where words.count > 1 && words[1].hasPrefix("avg10=") {
            guard let share = Double(words[1].dropFirst(6)), (0 ... 100).contains(share) else { continue }
            shares[words[0]] = share
        }
        return shares["some"].map { LinuxMemoryStall(some: $0, full: shares["full"] ?? 0) }
    }

    private func lines(_ path: String) -> [Substring] {
        read(path).map { String(decoding: $0, as: UTF8.self).split(separator: "\n") } ?? []
    }
}

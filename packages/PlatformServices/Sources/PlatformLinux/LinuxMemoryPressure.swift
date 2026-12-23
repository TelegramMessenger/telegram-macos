import Foundation
import PlatformServices

public protocol PortalMemoryBus: AnyObject {
    func onLowMemoryWarning(_ handler: @escaping (UInt8) -> Void) -> PlatformObservation
}

public final class LinuxMemoryPressure: PlatformMemoryPressure {
    private let bus: PortalMemoryBus?
    private let readFile: (String) -> Data?
    private let clock: () -> TimeInterval
    private let schedule: (@escaping () -> Void) -> PlatformObservation

    public init(bus: PortalMemoryBus?, readFile: @escaping (String) -> Data? = { try? Data(contentsOf: URL(fileURLWithPath: $0)) },
                clock: @escaping () -> TimeInterval = { PlatformClock.now },
                schedule: @escaping (@escaping () -> Void) -> PlatformObservation = { PlatformBlockObservation.repeating(every: 10, $0) }) {
        (self.bus, self.readFile, self.clock, self.schedule) = (bus, readFile, clock, schedule)
    }

    public func observe(on queue: DispatchQueue, _ handler: @escaping (PlatformMemoryPressureLevel) -> Void) -> PlatformObservation {
        let shortages = PlatformMemoryShortages(queue: queue, clock: clock, handler: handler)
        let warnings = bus?.onLowMemoryWarning { [weak shortages] value in
            guard value >= 50 else { return }
            shortages?.report(value == .max ? .critical : .warning)
            shortages?.report(nil)
        }
        var files = LinuxMemoryFiles(read: readFile)
        let readings = schedule { [weak shortages] in
            if let shortages { files.poll(shortages) }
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

    var previousGroup: String?
    var previousEvents: [Substring: UInt64] = [:]

    mutating func poll(_ shortages: PlatformMemoryShortages) {
        let group = self.group
        let system = [stall("/proc/pressure/memory"), group == "/" ? stall("/sys/fs/cgroup/memory.pressure") : nil].compactMap { $0 }
        let directory = group.flatMap { $0 == "/" ? nil : "/sys/fs/cgroup\($0)" }
        let app = directory.flatMap { stall($0 + "/memory.pressure") }
        var events: [Substring: UInt64] = [:]
        if let directory {
            for line in lines(directory + "/memory.events.local") {
                let pair = line.split(separator: " ")
                if pair.count == 2 { events[pair[0]] = UInt64(pair[1]) }
            }
        }
        func increased(_ key: Substring) -> Bool {
            guard group == previousGroup, let old = previousEvents[key], let new = events[key] else { return false }
            return new > old
        }
        let critical = increased("oom") || increased("oom_kill")
        let warning = increased("high") || increased("max")
        previousGroup = group
        previousEvents = events
        guard app != nil || !system.isEmpty || !events.isEmpty else { return }
        let systemLevel = isMostlyAvailable ? nil : system.compactMap(\.level).max()
        let event: PlatformMemoryPressureLevel? = critical ? .critical : warning ? .warning : nil
        shortages.report([systemLevel, app?.level, event].compactMap { $0 }.max())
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

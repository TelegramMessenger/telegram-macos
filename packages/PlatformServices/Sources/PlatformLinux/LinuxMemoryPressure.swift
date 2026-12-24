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

    public init(bus: PortalMemoryBus?, readFile: @escaping (String) -> Data? = {
                    #if os(Linux)
                    try? FileHandle(forReadingAtPath: $0)?.readToEnd()
                    #else
                    try? Data(contentsOf: URL(fileURLWithPath: $0))
                    #endif
                },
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

    var previousEvents: [Data: [Substring: UInt64]] = [:]

    mutating func poll(_ shortages: PlatformMemoryShortages) {
        let (group, legacy) = groups
        let mounts = lines("/proc/self/mountinfo").filter { $0.contains(" - cgroup") }
        let unified = group.map { directories(for: $0, legacy: false, mounts: mounts) } ?? []
        let pressure = unified.last?.firstReadable { stall($0 + "/memory.pressure") }
        let system = [stall("/proc/pressure/memory"), group == "/" ? pressure : nil].compactMap { $0 }
        let app = group == "/" ? nil : pressure
        let legacyDirectories = legacy.map { directories(for: $0, legacy: true, mounts: mounts) } ?? []
        let usesLegacy = !legacyDirectories.isEmpty
        var current: [Data: [Substring: UInt64]] = [:]
        var critical = false, warning = false
        for directory in usesLegacy ? legacyDirectories : unified {
            guard let events = directory.firstReadable({ counters(at: $0, legacy: usesLegacy) }) else { continue }
            current[directory.id] = events
            func increased(_ key: Substring) -> Bool {
                guard let old = previousEvents[directory.id]?[key], let new = events[key] else { return false }
                return new > old
            }
            if events["under_oom"] == 1 || increased("oom") || increased("oom_kill") { critical = true }
            if increased("failcnt") || increased("high") || increased("max") { warning = true }
        }
        previousEvents = current
        guard app != nil || !system.isEmpty || !current.isEmpty else { return }
        let systemLevel = isMostlyAvailable ? nil : system.compactMap(\.level).max()
        let event: PlatformMemoryPressureLevel? = critical ? .critical : warning ? .warning : nil
        shortages.report([systemLevel, app?.level, event].compactMap { $0 }.max())
    }

    private var groups: (unified: String?, memory: String?) {
        var unified: String?, memory: String?
        for line in lines("/proc/self/cgroup") {
            let fields = line.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3, fields[2].hasPrefix("/"), !fields[2].split(separator: "/").contains("..") else { continue }
            if fields[0] == "0", fields[1].isEmpty { unified = String(fields[2]) }
            if fields[1].split(separator: ",").contains("memory"), fields[2] != "/" { memory = String(fields[2]) }
        }
        return (unified, memory)
    }

    private struct GroupDirectory {
        let id: Data
        let paths: [String]

        func firstReadable<Value>(_ read: (String) -> Value?) -> Value? {
            for path in paths {
                if let value = read(path) { return value }
            }
            return nil
        }
    }

    private func directories(for group: String, legacy: Bool, mounts: [Substring]) -> [GroupDirectory] {
        func path(_ field: Substring) -> String {
            field.replacingOccurrences(of: "\\040", with: " ").replacingOccurrences(of: "\\011", with: "\t")
                .replacingOccurrences(of: "\\012", with: "\n").replacingOccurrences(of: "\\134", with: "\\")
        }
        let components = group.utf8.split(separator: 47)
        var mountPoints = Array(repeating: [String](), count: components.count + 1)
        if mounts.isEmpty { mountPoints[0] = [legacy ? "/sys/fs/cgroup/memory" : "/sys/fs/cgroup"] }
        for mount in mounts {
            let fields = mount.split(separator: " ")
            guard fields.count >= 10, fields[fields.count - 4] == "-",
                  fields[fields.count - 3] == (legacy ? "cgroup" : "cgroup2"),
                  !legacy || fields.last?.split(separator: ",").contains("memory") == true else { continue }
            let root = path(fields[3]), point = path(fields[4])
            guard root == "/" || group.utf8.elementsEqual(root.utf8) || group.utf8.starts(with: (root + "/").utf8) else { continue }
            let depth = root.utf8.split(separator: 47).count
            mountPoints[depth].append(point)
            if legacy { break }
        }
        var result: [GroupDirectory] = [], paths: [String] = []
        var unifiedID = "0::"
        for depth in mountPoints.indices {
            if depth > 0 {
                let suffix = "/" + String(decoding: components[depth - 1], as: UTF8.self)
                unifiedID += suffix
                paths = paths.map { $0 + suffix }
            }
            if !mountPoints[depth].isEmpty {
                let mounted = mountPoints[depth].sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
                var seen = Set<Data>()
                paths = (mounted + paths).filter { seen.insert(Data($0.utf8)).inserted }
            }
            guard !paths.isEmpty, !legacy || depth == components.count else { continue }
            result.append(GroupDirectory(id: Data((legacy ? paths[0] : unifiedID).utf8), paths: paths))
        }
        return result
    }

    private func counters(at directory: String, legacy: Bool) -> [Substring: UInt64]? {
        var events: [Substring: UInt64] = [:]
        if legacy, let count = lines(directory + "/memory.failcnt").first {
            events["failcnt"] = UInt64(count)
        }
        for line in lines(directory + (legacy ? "/memory.oom_control" : "/memory.events.local")) {
            let pair = line.split(whereSeparator: \.isWhitespace)
            if pair.count == 2 { events[pair[0]] = UInt64(pair[1]) }
        }
        return events.isEmpty ? nil : events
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

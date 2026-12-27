import Foundation
import PlatformServices

public protocol PortalMemoryBus: AnyObject {
    func onLowMemoryWarning(_ handler: @escaping (UInt8) -> Void) -> PlatformObservation
}

public final class LinuxMemoryPressure: PlatformMemoryPressure {
    private let bus: PortalMemoryBus?
    private let readFile: (String) -> Data?
    private let clock: () -> TimeInterval
    private let timer: PushOrPoll.Timer
    private let trigger: (@escaping () -> Void) -> PlatformObservation?

    public init(bus: PortalMemoryBus?, readFile: @escaping (String) -> Data? = {
                    #if os(Linux)
                    try? FileHandle(forReadingAtPath: $0)?.readToEnd()
                    #else
                    try? Data(contentsOf: URL(fileURLWithPath: $0))
                    #endif
                },
                clock: @escaping () -> TimeInterval = { PlatformClock.now },
                timer: @escaping (TimeInterval, @escaping () -> Void) -> PlatformObservation = { PlatformBlockObservation.repeating(every: $0, after: $0, $1) },
                trigger: @escaping (@escaping () -> Void) -> PlatformObservation? = LinuxMemoryPressure.stallTrigger) {
        (self.bus, self.readFile, self.clock, self.timer, self.trigger) = (bus, readFile, clock, timer, trigger)
    }

    public static func stallTrigger(_ fire: @escaping () -> Void) -> PlatformObservation? {
        #if os(Linux)
        LinuxPressureTrigger(path: "/proc/pressure/memory", fire: fire) ?? LinuxPressureTrigger.ownGroupPath().flatMap { LinuxPressureTrigger(path: $0, fire: fire) }
        #else
        nil
        #endif
    }

    public func observe(on queue: DispatchQueue, _ handler: @escaping (PlatformMemoryPressureLevel) -> Void) -> PlatformObservation {
        let shortages = PlatformMemoryShortages(queue: queue, clock: clock, handler: handler)
        let warnings = bus?.onLowMemoryWarning { [weak shortages] value in
            guard value >= 50 else { return }
            shortages?.report(value == .max ? .critical : .warning)
            shortages?.report(nil)
        }
        var files = LinuxMemoryFiles(read: readFile)
        let box = PushBox()
        let readings = PushOrPoll(silentEvery: 10, timer: timer, source: trigger) { [weak shortages, box] in
            if let shortages, shortages.isActive { box.push?.setSilent(files.poll(shortages)) }
        }
        box.push = readings
        readings.told()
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

    @discardableResult
    mutating func poll(_ shortages: PlatformMemoryShortages) -> Bool {
        let (group, legacy) = groups
        let mounts = lines("/proc/self/mountinfo").filter { $0.contains(" - cgroup") }
        let unified = group.map { directories(for: $0, mounts: mounts) } ?? []
        let pressure = unified.last?.firstReadable { stall($0 + "/memory.pressure") }
        let system = [stall("/proc/pressure/memory"), group == "/" ? pressure : nil].compactMap { $0 }
        let app = group == "/" ? nil : pressure
        let legacyDirectories = legacy.map { directories(for: $0.path, mounts: mounts, legacyID: $0.id) } ?? []
        let usesLegacy = !legacyDirectories.isEmpty
        var current: [Data: [Substring: UInt64]] = [:]
        var critical = false, warning = false
        for directory in usesLegacy ? legacyDirectories : unified {
            guard let events = counters(in: directory, legacy: usesLegacy) else { continue }
            current[directory.id] = events
            func increased(_ key: Substring) -> Bool {
                guard let old = previousEvents[directory.id]?[key], let new = events[key] else { return false }
                return new > old
            }
            if events["under_oom"] == 1 || increased("oom") || increased("oom_kill") { critical = true }
            if increased("failcnt") || increased("high") || increased("max") { warning = true }
        }
        previousEvents = current
        guard app != nil || !system.isEmpty || !current.isEmpty else { return false }
        let systemLevel = isMostlyAvailable ? nil : system.compactMap(\.level).max()
        let event: PlatformMemoryPressureLevel? = critical ? .critical : warning ? .warning : nil
        let level = [systemLevel, app?.level, event].compactMap { $0 }.max()
        shortages.report(level)
        return level != nil
    }

    private var groups: (unified: String?, memory: (path: String, id: Data)?) {
        var unified: String?, memory: (path: String, id: Data)?
        for line in lines("/proc/self/cgroup") {
            let fields = line.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3, fields[2].hasPrefix("/"), !fields[2].split(separator: "/").contains("..") else { continue }
            if fields[0] == "0", fields[1].isEmpty { unified = String(fields[2]) }
            if fields[1].split(separator: ",").contains("memory"), fields[2] != "/", let hierarchy = UInt32(fields[0]), hierarchy > 0 {
                memory = (String(fields[2]), Data(line.utf8))
            }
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

    private func directories(for group: String, mounts: [Substring], legacyID: Data? = nil) -> [GroupDirectory] {
        let legacy = legacyID != nil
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
            result.append(GroupDirectory(id: legacyID ?? Data(unifiedID.utf8), paths: paths))
        }
        return result
    }

    private func counters(in directory: GroupDirectory, legacy: Bool) -> [Substring: UInt64]? {
        guard legacy else { return directory.firstReadable { counters(at: $0 + "/memory.events.local") } }
        var events: [Substring: UInt64] = [:]
        events["failcnt"] = directory.firstReadable { lines($0 + "/memory.failcnt").first.flatMap { UInt64($0) } }
        for path in directory.paths {
            guard let control = counters(at: path + "/memory.oom_control") else { continue }
            if events["under_oom"] == nil, let value = control["under_oom"], value <= 1 { events["under_oom"] = value }
            events["oom_kill"] = events["oom_kill"] ?? control["oom_kill"]
            if events["under_oom"] != nil, events["oom_kill"] != nil { break }
        }
        return events.isEmpty ? nil : events
    }

    private func counters(at path: String) -> [Substring: UInt64]? {
        var events: [Substring: UInt64] = [:]
        for line in lines(path) {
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

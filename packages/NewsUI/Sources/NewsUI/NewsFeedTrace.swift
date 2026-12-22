import PlatformMac; import PlatformServices
import Foundation
import LoomUI

public enum NewsTraceMonitor {
    public static func installAtLaunch() {
        #if DEBUG
        guard NewsFeedTrace.enabled else { return }
        NewsFeedHitches.shared.start()
        NewsFeedTrace.log("hitch monitor installed at launch")
        #endif
    }

    @discardableResult
    public static func log(_ message: @autoclosure () -> String) -> Bool {
        #if DEBUG
        guard NewsFeedTrace.enabled else { return false }
        NewsFeedTrace.log(message())
        return true
        #else
        return false
        #endif
    }
}

enum NewsFeedTrace {
    static func ms(from start: TimeInterval, to end: TimeInterval = ProcessInfo.processInfo.systemUptime, digits: Int = 1) -> String {
        String(format: "%.\(digits)f", (end - start) * 1000)
    }

    #if DEBUG
    private static let file: FileHandle? = {
        guard let path = ProcessInfo.processInfo.environment["TG_NEWS_TRACE_FILE"], !path.isEmpty else { return nil }
        FileManager.default.createFile(atPath: path, contents: nil)
        return FileHandle(forWritingAtPath: path)
    }()
    private static let origin = ProcessInfo.processInfo.systemUptime

    static var enabled: Bool { file != nil }

    static func log(_ message: @autoclosure () -> String) {
        guard let file else { return }
        let line = String(format: "%9.3f ", ProcessInfo.processInfo.systemUptime - origin) + message() + "\n"
        if let data = line.data(using: .utf8) {
            file.write(data)
        }
    }

    static func time(_ instant: TimeInterval) -> String {
        String(format: "%.3f", instant - origin)
    }

    @discardableResult
    static func section<T>(_ tag: StaticString, _ body: () throws -> T) rethrows -> T {
        guard file != nil, Thread.isMainThread else { return try body() }
        NewsFeedHitches.shared.start()
        if NewsScrollJumps.shared.isActive {
            NewsScrollJumps.shared.note("\(tag)")
        }
        let started = ProcessInfo.processInfo.systemUptime
        defer { NewsFeedHitches.shared.record(tag, started: started, ended: ProcessInfo.processInfo.systemUptime) }
        return try body()
    }

    static func span(_ tag: StaticString, ms: Double) {
        guard file != nil, Thread.isMainThread, ms > 0 else { return }
        NewsFeedHitches.shared.start()
        let now = ProcessInfo.processInfo.systemUptime
        NewsFeedHitches.shared.record(tag, started: now - ms / 1000, ended: now)
    }

    static func probe<Owner: AnyObject>(_ name: String, owner: Owner, _ read: @escaping (Owner) -> Double?) {
        guard file != nil, Thread.isMainThread else { return }
        NewsFeedHitches.shared.start()
        NewsFeedHitches.shared.addProbe(name, owner: owner) { ($0 as? Owner).flatMap(read) }
    }
    #else
    static let enabled = false

    @inline(__always) static func log(_ message: @autoclosure () -> String) {}

    @inline(__always) @discardableResult
    static func section<T>(_ tag: StaticString, _ body: () throws -> T) rethrows -> T {
        try body()
    }

    @inline(__always) static func span(_ tag: StaticString, ms: Double) {}

    @inline(__always) static func probe<Owner: AnyObject>(_ name: String, owner: Owner, _ read: @escaping (Owner) -> Double?) {}
    #endif
}

#if DEBUG
final class NewsFeedHitches {
    static let shared = NewsFeedHitches()

    static let blockThreshold: TimeInterval = 0.008
    static let hitchThreshold: TimeInterval = 0.020
    static let summaryInterval: TimeInterval = 10

    private struct Probe {
        let name: String
        weak var owner: AnyObject?
        let read: (AnyObject) -> Double?
        var start: Double?

        func value() -> Double? { owner.flatMap(read) }
    }

    private static let displayStartOrder = 1_500_000
    private static let displayEndOrder = 2_000_001

    private var observer: CFRunLoopObserver?
    private var displayObservers: [CFRunLoopObserver] = []
    private var displayStarted: TimeInterval = 0
    private var probes: [Probe] = []
    private var iterationStarted: TimeInterval = 0
    private var sectionTotals: [String: (time: TimeInterval, count: Int)] = [:]
    private var sectionOrder: [String] = []
    private var blocks = 0
    private var hitches = 0
    private var worst: TimeInterval = 0
    private var iterations = 0
    private var lastSummary: TimeInterval = 0

    func start() {
        guard observer == nil, NewsFeedTrace.enabled, Thread.isMainThread else { return }
        lastSummary = ProcessInfo.processInfo.systemUptime
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let created = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activities, true, Int.max) { [weak self] _, activity in
            self?.observe(activity)
        }
        observer = created
        CFRunLoopAddObserver(CFRunLoopGetMain(), created, .commonModes)
        observeDisplayAndCommit()
        observeLoomFrames()
        iterationStarted = ProcessInfo.processInfo.systemUptime
        NewsFeedTrace.log("hitches monitor on block > \(Int(NewsFeedHitches.blockThreshold * 1000)) ms hitch > \(Int(NewsFeedHitches.hitchThreshold * 1000)) ms")
    }

    private func observeDisplayAndCommit() {
        let activity = CFRunLoopActivity.beforeWaiting.rawValue
        let before = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activity, true, NewsFeedHitches.displayStartOrder) { [weak self] _, _ in
            self?.displayStarted = ProcessInfo.processInfo.systemUptime
        }
        let after = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activity, true, NewsFeedHitches.displayEndOrder) { [weak self] _, _ in
            guard let self, self.displayStarted > 0 else { return }
            self.record("display.commit", started: self.displayStarted, ended: ProcessInfo.processInfo.systemUptime)
            self.displayStarted = 0
        }
        for created in [before, after].compactMap({ $0 }) {
            CFRunLoopAddObserver(CFRunLoopGetMain(), created, .commonModes)
            displayObservers.append(created)
        }
    }

    private func observeLoomFrames() {
        let previous = LoomView.frameClockProbe
        LoomView.frameClockProbe = { [weak self] sample in
            previous?(sample)
            self?.record("loom.frame", started: sample.start, ended: sample.end)
        }
    }

    func addProbe(_ name: String, owner: AnyObject, _ read: @escaping (AnyObject) -> Double?) {
        guard observer != nil else { return }
        var probe = Probe(name: name, owner: owner, read: read)
        probe.start = probe.value()
        probes.append(probe)
    }

    func record(_ tag: StaticString, started: TimeInterval, ended: TimeInterval) {
        guard observer != nil else { return }
        let name = "\(tag)"
        let elapsed = ended - max(started, iterationStarted)
        if let total = sectionTotals[name] {
            sectionTotals[name] = (total.time + max(0, elapsed), total.count + 1)
        } else {
            sectionOrder.append(name)
            sectionTotals[name] = (max(0, elapsed), 1)
        }
    }

    private func observe(_ activity: CFRunLoopActivity) {
        let now = ProcessInfo.processInfo.systemUptime
        if activity.contains(.afterWaiting) {
            iterationStarted = now
            for index in probes.indices {
                probes[index].start = probes[index].value()
            }
            return
        }
        let duration = now - iterationStarted
        iterations += 1
        if duration > NewsFeedHitches.blockThreshold {
            blocks += 1
            worst = max(worst, duration)
            let hitch = duration > NewsFeedHitches.hitchThreshold
            if hitch {
                hitches += 1
            }
            var parts = sectionOrder.map { name -> String in
                let total = sectionTotals[name] ?? (0, 0)
                return String(format: "%@ %.1f x%d", name, total.time * 1000, total.count)
            }
            parts.append(contentsOf: probeDeltas())
            let source = NewsFeedHitches.describe(Platform.current.input.nativeEvent, iterationStarted: iterationStarted)
            NewsFeedTrace.log(String(format: "%@ main %.1f ms at %@ [%@]%@", hitch ? "hitch" : "block", duration * 1000, NewsFeedTrace.time(iterationStarted), parts.isEmpty ? "unattributed" : parts.joined(separator: ", "), source))
            if hitch, let scrolling = NewsScrollJumps.shared.activeScroll() {
                NewsFeedTrace.log(String(format: "STUTTER main %.1f ms at %@ while %@ [%@]%@", duration * 1000, NewsFeedTrace.time(iterationStarted), scrolling, parts.isEmpty ? "unattributed" : parts.joined(separator: ", "), source))
            }
        }
        NewsScrollJumps.shared.tick()
        sectionTotals.removeAll(keepingCapacity: true)
        sectionOrder.removeAll(keepingCapacity: true)
        if now - lastSummary > NewsFeedHitches.summaryInterval {
            lastSummary = now
            NewsFeedTrace.log(String(format: "hitches session iterations %d blocks>8ms %d hitches>20ms %d worst %.1f ms jumps %d worst jump %.1f pt visual jumps %d worst %.1f pt", iterations, blocks, hitches, worst * 1000, NewsScrollJumps.shared.jumps, Double(NewsScrollJumps.shared.worstJump), NewsScrollJumps.shared.visualJumps, Double(NewsScrollJumps.shared.worstVisualJump)))
        }
        iterationStarted = now
    }

    private static func describe(_ event: PlatformInputEvent?, iterationStarted: TimeInterval) -> String {
        guard let event, event.timestamp >= iterationStarted - 0.5 else { return "" }
        let age = (ProcessInfo.processInfo.systemUptime - event.timestamp) * 1000
        switch event.kind {
        case .scroll:
            return String(format: " event scroll %@ %.0f ms ago", NewsScrollJumps.phase(of: event), age)
        default:
            return String(format: " event %@ %.0f ms ago", "\(event.kind)", age)
        }
    }

    private func probeDeltas() -> [String] {
        probes.removeAll { $0.owner == nil }
        var parts: [String] = []
        for probe in probes {
            guard let start = probe.start, let end = probe.value(), end - start >= 0.05 else { continue }
            parts.append(String(format: "%@ %.1f", probe.name, end - start))
        }
        return parts
    }
}
#endif

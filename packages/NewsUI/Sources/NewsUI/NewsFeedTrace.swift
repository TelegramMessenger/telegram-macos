import AppKit
import QuartzCore

public enum NewsTraceMonitor {
    public static func installAtLaunch() {
        #if DEBUG || LOOM_BENCH
        guard NewsFeedTrace.enabled else { return }
        NewsFeedHitches.shared.start()
        NewsFeedTrace.log("hitch monitor installed at launch")
        #endif
    }

    public static var scrollJumps: (count: Int, worst: Double, visual: Int, worstVisual: Double) {
        #if DEBUG || LOOM_BENCH
        let jumps = NewsScrollJumps.shared
        return (jumps.jumps, Double(jumps.worstJump), jumps.visualJumps, Double(jumps.worstVisualJump))
        #else
        return (0, 0, 0, 0)
        #endif
    }

    public static func resetScrollJumps() {
        #if DEBUG || LOOM_BENCH
        NewsScrollJumps.shared.resetCounts()
        #endif
    }

    public static func noteScrollInput(_ event: NSEvent) {
        #if DEBUG || LOOM_BENCH
        guard NewsScrollJumps.shared.isActive else { return }
        NewsScrollJumps.shared.noteWheel(event)
        #endif
    }

    @discardableResult
    public static func log(_ message: @autoclosure () -> String) -> Bool {
        #if DEBUG || LOOM_BENCH
        guard NewsFeedTrace.enabled else { return false }
        NewsFeedTrace.log(message())
        return true
        #else
        return false
        #endif
    }
}

enum NewsFeedTrace {
    #if DEBUG || LOOM_BENCH
    private static let file: FileHandle? = {
        guard let path = ProcessInfo.processInfo.environment["TG_NEWS_TRACE_FILE"], !path.isEmpty else { return nil }
        FileManager.default.createFile(atPath: path, contents: nil)
        return FileHandle(forWritingAtPath: path)
    }()
    private static let origin = CACurrentMediaTime()

    static var enabled: Bool { file != nil }

    static func log(_ message: @autoclosure () -> String) {
        guard let file else { return }
        let line = String(format: "%9.3f ", CACurrentMediaTime() - origin) + message() + "\n"
        if let data = line.data(using: .utf8) {
            file.write(data)
        }
    }

    static func time(_ instant: CFTimeInterval) -> String {
        String(format: "%.3f", instant - origin)
    }

    @discardableResult
    static func section<T>(_ tag: StaticString, _ body: () throws -> T) rethrows -> T {
        guard file != nil, Thread.isMainThread else { return try body() }
        NewsFeedHitches.shared.start()
        if NewsScrollJumps.shared.isActive {
            NewsScrollJumps.shared.note("\(tag)")
        }
        let started = CACurrentMediaTime()
        defer { NewsFeedHitches.shared.record(tag, started: started, ended: CACurrentMediaTime()) }
        return try body()
    }

    static func span(_ tag: StaticString, ms: Double) {
        guard file != nil, Thread.isMainThread, ms > 0 else { return }
        NewsFeedHitches.shared.start()
        let now = CACurrentMediaTime()
        NewsFeedHitches.shared.record(tag, started: now - ms / 1000, ended: now)
    }

    static func probe(_ name: String, _ read: @escaping () -> Double?) {
        guard file != nil, Thread.isMainThread else { return }
        NewsFeedHitches.shared.start()
        NewsFeedHitches.shared.addProbe(name, read)
    }
    #else
    static let enabled = false

    @inline(__always) static func log(_ message: @autoclosure () -> String) {}

    @inline(__always) static func time(_ instant: CFTimeInterval) -> String { "" }

    @inline(__always) @discardableResult
    static func section<T>(_ tag: StaticString, _ body: () throws -> T) rethrows -> T {
        try body()
    }

    @inline(__always) static func span(_ tag: StaticString, ms: Double) {}

    @inline(__always) static func probe(_ name: String, _ read: @escaping () -> Double?) {}
    #endif
}

#if DEBUG || LOOM_BENCH
final class NewsFeedHitches {
    static let shared = NewsFeedHitches()

    static let blockThreshold: CFTimeInterval = 0.008
    static let hitchThreshold: CFTimeInterval = 0.020
    static let summaryInterval: CFTimeInterval = 10

    private var observer: CFRunLoopObserver?
    private var commitArmed = false
    private var commitEnded: CFTimeInterval = 0
    private var commitFloor: CFTimeInterval = 0
    private var lastSectionEnded: CFTimeInterval = 0
    private var probes: [(name: String, read: () -> Double?)] = []
    private var probeStarts: [Double?] = []
    private var iterationStarted: CFTimeInterval = 0
    private var sectionTotals: [String: (time: CFTimeInterval, count: Int)] = [:]
    private var sectionOrder: [String] = []
    private var blocks = 0
    private var hitches = 0
    private var worst: CFTimeInterval = 0
    private var iterations = 0
    private var lastSummary: CFTimeInterval = 0

    func start() {
        guard observer == nil, NewsFeedTrace.enabled, Thread.isMainThread else { return }
        lastSummary = CACurrentMediaTime()
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let created = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activities, true, Int.max) { [weak self] _, activity in
            self?.observe(activity)
        }
        observer = created
        CFRunLoopAddObserver(CFRunLoopGetMain(), created, .commonModes)
        iterationStarted = CACurrentMediaTime()
        NewsFeedTrace.log("hitches monitor on block > \(Int(NewsFeedHitches.blockThreshold * 1000)) ms hitch > \(Int(NewsFeedHitches.hitchThreshold * 1000)) ms")
    }

    func addProbe(_ name: String, _ read: @escaping () -> Double?) {
        guard observer != nil else { return }
        probes.append((name, read))
        probeStarts.append(read())
    }

    func record(_ tag: StaticString, started: CFTimeInterval, ended: CFTimeInterval) {
        guard observer != nil else { return }
        armCommitMarker()
        lastSectionEnded = max(lastSectionEnded, ended)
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
        let now = CACurrentMediaTime()
        if activity.contains(.afterWaiting) {
            iterationStarted = now
            if !probes.isEmpty {
                probeStarts = probes.map { $0.read() }
            }
            return
        }
        let duration = now - iterationStarted
        iterations += 1
        let commit = commitEnded >= iterationStarted ? commitEnded - commitFloor : nil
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
            let commitText = commit.map { String(format: "commit %.1f ms", $0 * 1000) } ?? "no commit"
            NewsFeedTrace.log(String(format: "%@ main %.1f ms at %@ [%@] %@", hitch ? "hitch" : "block", duration * 1000, NewsFeedTrace.time(iterationStarted), parts.isEmpty ? "unattributed" : parts.joined(separator: ", "), commitText))
            if hitch, let scrolling = NewsScrollJumps.shared.activeScroll() {
                NewsFeedTrace.log(String(format: "STUTTER main %.1f ms at %@ while %@ [%@] %@", duration * 1000, NewsFeedTrace.time(iterationStarted), scrolling, parts.isEmpty ? "unattributed" : parts.joined(separator: ", "), commitText))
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

    private func armCommitMarker() {
        guard !commitArmed else { return }
        commitArmed = true
        let previous = CATransaction.completionBlock()
        CATransaction.setCompletionBlock { [weak self] in
            self?.commitCompleted()
            previous?()
        }
    }

    private func commitCompleted() {
        commitArmed = false
        commitEnded = CACurrentMediaTime()
        commitFloor = max(iterationStarted, lastSectionEnded)
    }

    private func probeDeltas() -> [String] {
        var parts: [String] = []
        var alive: [(name: String, read: () -> Double?)] = []
        var starts: [Double?] = []
        for (index, probe) in probes.enumerated() {
            guard let end = probe.read() else { continue }
            alive.append(probe)
            starts.append(probeStarts[index])
            if let start = probeStarts[index], end - start >= 0.05 {
                parts.append(String(format: "%@ %.1f", probe.name, end - start))
            }
        }
        probes = alive
        probeStarts = starts
        return parts
    }
}
#endif

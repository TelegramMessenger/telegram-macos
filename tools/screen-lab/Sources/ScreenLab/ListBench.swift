import os
import AppKit
import QuartzCore
import TGUIKit
import InputDataUI
import ShortPeerRow
import LoomCore
import LoomUI
import LoomBenchKit

struct ListBenchOp {
    let name: String
    let run: () -> Void
}

struct ListBenchSide {
    let side: ScreenSide
    var scroll: ((CGFloat) -> Void)? = nil
    var ops: [ListBenchOp] = []
    var applied: (() -> Bool)? = nil
    var report: (() -> String)? = nil
}

struct ListBenchSet {
    let name: String
    let summary: String
    let windowSize: NSSize
    var direction: CGFloat = 1
    var wheelDirection: CGFloat? = nil
    let prepare: () -> Void
    let legacy: (() -> ListBenchSide)?
    let loom: () -> ListBenchSide
}

final class ListBenchDriver {
    private let root: NSView
    private let custom: ((CGFloat) -> Void)?
    private weak var loomView: LoomView?
    private weak var element: Element?
    private weak var scrollView: NSScrollView?

    init(root: NSView, custom: ((CGFloat) -> Void)?) {
        self.root = root
        self.custom = custom
        locate()
    }

    var kind: String {
        if custom != nil { return "custom" }
        if element != nil { return "loom" }
        if scrollView != nil { return "nsscroll" }
        return "none"
    }

    private func locate() {
        var queue: [NSView] = [root]
        var scrolls: [NSScrollView] = []
        while !queue.isEmpty {
            let next = queue.removeFirst()
            if let view = next as? LoomView, element == nil {
                var best: Element?
                view.runtime.root.forEachDescendant { e in
                    guard e.kind == .scroll, e.contentSize.height > e.frame.height + 1 else { return }
                    if best == nil || e.contentSize.height > best!.contentSize.height { best = e }
                }
                if view.runtime.root.kind == .scroll, view.runtime.root.contentSize.height > (best?.contentSize.height ?? 0) { best = view.runtime.root }
                if let best {
                    loomView = view
                    element = best
                }
            }
            if let scroll = next as? NSScrollView, let doc = scroll.documentView, doc.frame.height > scroll.contentView.bounds.height + 1 {
                scrolls.append(scroll)
            }
            queue.append(contentsOf: next.subviews)
        }
        if element == nil {
            scrollView = scrolls.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
        }
    }

    var loom: (view: LoomView, element: Element)? {
        guard let loomView, let element else { return nil }
        return (loomView, element)
    }

    var offset: CGFloat {
        if let element { return element.scrollOffset.y }
        if let scrollView { return scrollView.contentView.bounds.minY }
        return 0
    }

    func scroll(by dy: CGFloat) {
        guard dy != 0 else { return }
        if let custom {
            custom(dy)
        } else if let loomView, let element {
            loomView.scroll(element, by: dy)
        } else if let scrollView {
            let clip = scrollView.contentView
            let maxY = max(0, (scrollView.documentView?.frame.height ?? 0) - clip.bounds.height)
            let y = min(max(clip.bounds.minY + dy, -scrollView.contentInsets.top), maxY)
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
            scrollView.reflectScrolledClipView(clip)
        }
    }
}

final class ListBenchFrames: NSObject {
    static let traceGaps = ProcessInfo.processInfo.environment["LISTBENCH_TRACE_GAPS"] == "1"

    static let traceWaits = ProcessInfo.processInfo.environment["LISTBENCH_TRACE_WAITS"] == "1"

    struct Frame {
        var start: Double
        var timestamp: Double
        var target: Double
        var end: Double
        var mainCPU: Double
        var offCPU = 0.0
    }

    private(set) var frames: [Frame] = []
    private(set) var period: Double = 1.0 / 60
    private(set) var clock = "timer"
    private var pending = false
    private var observer: CFRunLoopObserver?
    private var displayLink: AnyObject?
    private var timer: DispatchSourceTimer?
    private var step: ((Double) -> Bool)?
    private var finished = false
    let fps: Double

    override init() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        var fps = Double(screen?.loomMaximumFramesPerSecondValue ?? 60)
        if let forced = Double(ProcessInfo.processInfo.environment["LISTBENCH_FPS"] ?? "") { fps = forced }
        self.fps = max(30, fps)
        super.init()
        period = 1 / self.fps
    }

    func run(_ step: @escaping (_ now: Double) -> Bool) {
        frames.removeAll(keepingCapacity: true)
        finished = false
        pending = false
        self.step = step
        observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, Int.max) { [weak self] _, _ in
            self?.finishPendingFrame()
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        startClock()
        let limit = Date().addingTimeInterval(30)
        while !finished, Date() < limit {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        stopClock()
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observer = nil
        finishPendingFrame()
        self.step = nil
    }

    private func startClock() {
        if ProcessInfo.processInfo.environment["LISTBENCH_TIMER"] == nil, #available(macOS 14.0, *), let screen = NSScreen.main ?? NSScreen.screens.first {
            let link = screen.displayLink(target: self, selector: #selector(linkTick(_:)))
            let rate = Float(fps)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
            link.add(to: .main, forMode: .common)
            displayLink = link
            clock = "CADisplayLink \(Int(fps)) Hz"
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        let start = CACurrentMediaTime()
        var n = -1.0
        timer.schedule(deadline: .now(), repeating: period, leeway: .nanoseconds(0))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let now = CACurrentMediaTime()
            n = max(n + 1, ((now - start) / self.period).rounded(.down))
            let ts = start + n * self.period
            self.tick(timestamp: ts, target: ts + self.period)
        }
        timer.resume()
        self.timer = timer
        clock = "timer \(Int(fps)) Hz"
    }

    private func stopClock() {
        if #available(macOS 14.0, *), let link = displayLink as? CADisplayLink {
            link.invalidate()
        }
        displayLink = nil
        timer?.cancel()
        timer = nil
    }

    @available(macOS 14.0, *)
    @objc private func linkTick(_ link: CADisplayLink) {
        let p = link.targetTimestamp - link.timestamp
        if p > 0.001, p < 0.05 { period = p }
        tick(timestamp: link.timestamp, target: link.targetTimestamp)
    }

    private func finishPendingFrame() {
        guard pending else { return }
        pending = false
        let end = CACurrentMediaTime()
        let index = frames.count - 1
        frames[index].end = end
        if Self.traceWaits {
            let frame = frames[index]
            let cpu = Measure.mainCPU() - frame.mainCPU
            frames[index].offCPU = max(0, (end - frame.start) * 1000 - cpu)
            os_signpost(.end, log: listBenchLog, name: "Scroll frame", "offCPU_ms=%{public}.3f", frames[index].offCPU)
        }
    }

    private func tick(timestamp: Double, target: Double) {
        guard !finished, let step else { return }
        finishPendingFrame()
        let start = CACurrentMediaTime()
        let cpu = Self.traceGaps || Self.traceWaits ? Measure.mainCPU() : 0
        if Self.traceWaits { os_signpost(.begin, log: listBenchLog, name: "Scroll frame") }
        frames.append(Frame(start: start, timestamp: timestamp, target: target, end: start, mainCPU: cpu))
        pending = true
        if !step(start) { finished = true }
    }

    struct Stats {
        var frames = 0
        var seconds = 0.0
        var hitchMs = 0.0
        var dropped = 0
        var workP50 = 0.0
        var workP99 = 0.0
        var intervalP50 = 0.0
        var intervalP99 = 0.0
        var longest = 0.0
        var overBudget = 0
        var lateWakes = 0
        var lateWakeMs = 0.0
        var offCPU: [Double] = []
        var work: [Double] = []
        var intervals: [Double] = []
    }

    func stats(from: Int = 0, to: Int? = nil) -> Stats {
        let list = Array(frames[from ..< (to ?? frames.count)])
        guard list.count > 1 else { return Stats() }
        var s = Stats()
        s.frames = list.count
        var presented: [Double] = []
        for f in list {
            let late = max(0, f.end - f.target)
            presented.append(f.target + (late > 0 ? (late / period).rounded(.up) * period : 0))
        }
        var intervals: [Double] = []
        for i in 1 ..< presented.count {
            let d = max(0, presented[i] - presented[i - 1])
            intervals.append(d)
            let extra = d - period
            if extra > period * 0.5 {
                s.hitchMs += extra * 1000
                s.dropped += Int((extra / period).rounded())
            }
        }
        s.seconds = presented.last! - presented.first! + period
        let work = list.map { ($0.end - $0.start) * 1000 }.sorted()
        intervals.sort()
        s.workP50 = work[work.count / 2]
        s.workP99 = work[min(work.count - 1, Int(Double(work.count) * 0.99))]
        s.longest = work.last ?? 0
        s.overBudget = work.filter { $0 > period * 1000 }.count
        for f in list where f.start - f.timestamp > period * 0.5 {
            s.lateWakes += 1
            s.lateWakeMs += (f.start - f.timestamp) * 1000
        }
        s.intervalP50 = intervals[intervals.count / 2] * 1000
        s.intervalP99 = intervals[min(intervals.count - 1, Int(Double(intervals.count) * 0.99))] * 1000
        if Self.traceWaits { s.offCPU = list.map(\.offCPU) }
        s.work = work
        s.intervals = intervals
        return s
    }
}

enum ListBench {
    enum Mode {
        case full, scrollGate, fixedScroll, wheelScroll
    }

    static let sets: [ListBenchSet] = ListBenchSets.all

    static func set(_ name: String) -> ListBenchSet? { sets.first { $0.name == name } }

    static func median(_ v: [Double]) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    static func emit(_ key: String, _ value: Double) {
        print("lb \(key)=\(value)")
    }

    private static func p95(_ samples: [Double]) -> Double {
        guard !samples.isEmpty else { return 0 }
        let index = Int(ceil(Double(samples.count) * 0.95)) - 1
        return samples.sorted()[index]
    }

    private static func runFixed(driver: ListBenchDriver, window: NSWindow, set: ListBenchSet, fps: Double,
                                 duration: Double, fling: (Double) -> (Double) -> Double, velocities: [Double]) {
        let environment = ProcessInfo.processInfo.environment
        let repeats = max(1, environment["LB_FIXED_REPEAT"].flatMap(Int.init) ?? 1)
        var speed: Double?
        if let setting = environment["LB_FIXED_VELOCITY"] {
            guard let value = Double(setting), value.isFinite, value > 0 else {
                print("LB_FIXED_VELOCITY must be a positive finite speed in points per second")
                emit("failed", 1)
                return
            }
            speed = value
            emit("fixedVelocity", value)
        }
        if repeats > 1 { print("lb fixedStart pid=\(getpid())"); fflush(stdout); Measure.pump(2) }
        let ticks = Int(ceil(duration * fps))
        let limits = [0.125, 0.25, 0.5, 1, 2, 4, 8, 16, 32]
        var histogram = [Int](repeating: 0, count: limits.count + 1)
        var callback = 0.0, display = 0.0, runLoop = 0.0, flush = 0.0
        var distance = 0.0
        let initialCommit = CACommitCounter.read()
        var lastCommit = initialCommit
        var multipleCommitFrames = 0
        let markedTick = Int(environment["LISTBENCH_MARK_TICK"] ?? "")
        let shots = environment["LISTBENCH_SHOTS"].map { URL(fileURLWithPath: $0) }
        if shots != nil, let screen = NSScreen.main ?? NSScreen.screens.first {
            let origin = screen.visibleFrame.origin
            window.setFrameOrigin(CGPoint(x: origin.x + 40, y: origin.y + 40))
            window.orderFrontRegardless()
            Measure.pump(0.6)
        }
        let shotTicks: Set<Int> = [8, 30, 90, 180]
        var shotIndex = 0
        func shoot(_ name: String) {
            guard let shots else { return }
            Measure.pump(0.4)
            CATransaction.flush()
            usleep(80_000)
            guard let image = Shot.captureOnScreen(window),
                  let dest = CGImageDestinationCreateWithURL(shots.appendingPathComponent("\(name).png") as CFURL, "public.png" as CFString, 1, nil) else {
                print("lb shotFailed=\(name)")
                return
            }
            CGImageDestinationAddImage(dest, image, nil)
            CGImageDestinationFinalize(dest)
        }
        var frameIndex = 0
        var perFrame: [(Double, Int, Double, Double, Double)] = []
        let start = Measure.counters().instructions
        let batchesFrames = environment["LISTBENCH_FRAMES"] == "1"
        for _ in 0..<repeats {
            for velocity in velocities {
                let offset = driver.offset
                if batchesFrames { LoomView.beginFrameBatching() }
                let position: (Double) -> Double
                if let speed {
                    let signedVelocity = velocity < 0 ? -speed : speed
                    position = { signedVelocity * $0 }
                } else {
                    position = fling(velocity)
                }
                var previous = 0.0
                for tick in 1...ticks {
                    let next = position(min(duration, Double(tick) / fps))
                    let before = Measure.counters().instructions
                    var afterCallback = 0.0, afterDisplay = 0.0, afterRunLoop = 0.0, afterFlush = 0.0
                    let frame = {
                        driver.scroll(by: CGFloat(next - previous) * set.direction)
                        afterCallback = Measure.counters().instructions
                        window.displayIfNeeded()
                        afterDisplay = Measure.counters().instructions
                        RunLoop.current.run(mode: .default, before: .distantPast)
                        afterRunLoop = Measure.counters().instructions
                        CATransaction.flush()
                        afterFlush = Measure.counters().instructions
                        Measure.finishPass()
                    }
                    frameIndex += 1
                    let signpost = OSSignpostID(log: listBenchLog)
                    os_signpost(.begin, log: listBenchLog, name: "frame", signpostID: signpost, "%d", frameIndex)
                    if markedTick == frameIndex { listBenchMarkedFrame(frame) } else { frame() }
                    if shots != nil, shotTicks.contains(tick) {
                        if batchesFrames { LoomView.endFrameBatching() }
                        shoot(String(format: "f%02d-t%03d", shotIndex, tick))
                        if batchesFrames { LoomView.beginFrameBatching() }
                    }
                    os_signpost(.end, log: listBenchLog, name: "frame", signpostID: signpost, "%d", Int(Measure.counters().instructions - before))
                    perFrame.append((afterFlush - before, frameIndex, Double(driver.offset), afterCallback - before, afterDisplay - afterCallback))
                    callback += afterCallback - before
                    display += afterDisplay - afterCallback
                    runLoop += afterRunLoop - afterDisplay
                    flush += afterFlush - afterRunLoop
                    let work = afterFlush - before
                    histogram[limits.firstIndex(where: { work <= $0 }) ?? limits.count] += 1
                    if let before = lastCommit, let after = CACommitCounter.read() {
                        if after &- before > 1 { multipleCommitFrames += 1 }
                        lastCommit = after
                    }
                    previous = next
                }
                distance += abs(Double(driver.offset - offset))
                if batchesFrames {
                    LoomView.endFrameBatching()
                    Measure.pump(0.05)
                }
                if shots != nil {
                    shoot(String(format: "f%02d-end", shotIndex))
                    shotIndex += 1
                }
            }
        }
        let instructions = Measure.counters().instructions - start
        let frames = Double(ticks * velocities.count * repeats)
        emit("fixedFrames", frames)
        emit("fixedScrolledScreens", distance / Double(set.windowSize.height))
        emit("fixedMainMInstrPerFrame", instructions / frames)
        emit("fixedHandlerMInstrPerFrame", callback / frames)
        emit("fixedDisplayMInstrPerFrame", display / frames)
        emit("fixedRunLoopMInstrPerFrame", runLoop / frames)
        emit("fixedFlushMInstrPerFrame", flush / frames)
        emit("fixedHarnessMInstrPerFrame", (instructions - callback - display - runLoop - flush) / frames)
        if let initialCommit, let finalCommit = lastCommit {
            emit("fixedCACommitsPerFrame", Double(finalCommit &- initialCommit) / frames)
            emit("fixedMultipleCommitFrames", Double(multipleCommitFrames))
        } else {
            print("lb fixedCACommitsPerFrame=unavailable")
        }
        for (index, limit) in limits.enumerated() {
            let lower = index == 0 ? 0 : limits[index - 1]
            emit("fixedFrames\(lower)To\(limit)MInstr", Double(histogram[index]))
        }
        emit("fixedFramesOver32MInstr", Double(histogram[limits.count]))
        let sortedFrames = perFrame.map { $0.0 }.sorted()
        if !sortedFrames.isEmpty {
            emit("fixedFrameP99MInstr", sortedFrames[min(sortedFrames.count - 1, Int(Double(sortedFrames.count) * 0.99))])
            emit("fixedFrameMaxMInstr", sortedFrames[sortedFrames.count - 1])
        }
        if let top = Int(environment["LISTBENCH_FRAME_TOP"] ?? "") {
            for frame in perFrame.sorted(by: { $0.0 > $1.0 }).prefix(top) {
                print(String(format: "lb frame tick=%d offset=%.0f MInstr=%.2f handler=%.2f display=%.2f", frame.1, frame.2, frame.0, frame.3, frame.4))
            }
        }
    }

    static func runSide(_ set: ListBenchSet, side name: String, mode: Mode = .full) {
        Bootstrap.install()
        _ = LabLoom.environment
        set.prepare()
        let window = PerfSide.window(set.windowSize, index: 0)
        Measure.pump(0.5)
        let mem0 = Measure.footprintKB()
        var made: ListBenchSide?
        let (open, ok) = Sample.take {
            autoreleasepool {
                let s: ListBenchSide
                if name == "legacy" {
                    guard let makeLegacy = set.legacy else { return false }
                    s = makeLegacy()
                } else {
                    s = set.loom()
                }
                if ProcessInfo.processInfo.environment["LISTBENCH_SHOTS"] != nil,
                   let screen = s.side.content as? LoomScreenController,
                   let avatars = screen.images as? LoomPeerAvatars {
                    avatars.loadsPlaceholdersSynchronously = true
                }
                made = s
                return PerfSide.show(s.side, in: window) && Measure.spin(until: s.side.ready, timeout: 60)
            }
        }
        guard ok, let bench = made else {
            print("lb failed=1")
            return
        }
        emit("openFirstFrame", open.wall)
        emit("openMainCPU", open.main)
        Measure.pump(1.0)
        let openFootprint = Measure.footprintKB()
        emit("scale", window.backingScaleFactor)
        emit("memoryOpen", (openFootprint - mem0) / 1024)
        emit("memoryOpenAbsolute", openFootprint / 1024)

        let driver = ListBenchDriver(root: bench.side.content.view, custom: bench.scroll)
        print("lb driver=\(driver.kind)")
        let frames = ListBenchFrames()
        let viewport = set.windowSize.height
        let decay = -1000 * log(0.998)
        let fling: (Double) -> (Double) -> Double = { velocity in { time in velocity * (1 - exp(-decay * time)) / decay } }
        let flingSeconds = 2.2
        let velocities = [7000.0, -7000.0, 7000.0, -7000.0]
        if mode == .wheelScroll {
            ListBenchWheel.run(driver: driver, window: window, set: set)
            return
        }
        if mode == .fixedScroll {
            runFixed(driver: driver, window: window, set: set, fps: frames.fps, duration: flingSeconds, fling: fling, velocities: velocities)
            return
        }
        var scrolled = 0.0
        var cpu = 0.0
        var all: [ListBenchFrames.Stats] = []

        func motion(_ position: @escaping (Double) -> Double, duration: Double, stallAt: Double? = nil) -> ListBenchFrames.Stats {
            var t0 = -1.0
            var travelled = 0.0
            var stalled = false
            let cpu0 = Measure.mainCPU()
            let offset0 = driver.offset
            frames.run { now in
                if t0 < 0 { t0 = now }
                let t = now - t0
                if let stallAt, !stalled, t >= stallAt {
                    stalled = true
                    usleep(200_000)
                }
                let target = position(min(t, duration))
                let dy = target - travelled
                travelled = target
                driver.scroll(by: CGFloat(dy) * set.direction)
                return t < duration
            }
            cpu += Measure.mainCPU() - cpu0
            scrolled += abs(Double(driver.offset - offset0))
            let stats = frames.stats()
            if ListBenchFrames.traceGaps {
                for (previous, current) in zip(frames.frames, frames.frames.dropFirst()) {
                    let gap = current.start - previous.start
                    guard gap >= frames.period * 1.5 else { continue }
                    print(String(format: "lb gap=%.2f ms at %.3f s, previous work %.2f ms, wake %.2f ms, main CPU %.2f ms",
                                 gap * 1000, current.start - frames.frames[0].start, (previous.end - previous.start) * 1000,
                                 (current.start - current.timestamp) * 1000, current.mainCPU - previous.mainCPU))
                }
                print(String(format: "lb motion=%.1fs: %d drops, %.2f ms longest work", duration, stats.dropped, stats.longest))
            }
            return stats
        }

        Measure.pump(0.3)
        let idle0 = driver.loom?.view.metrics
        let steady = motion({ t in 1500 * t }, duration: 2.5)
        all.append(steady)
        Measure.pump(0.3)
        var flingStats: [ListBenchFrames.Stats] = []
        for v in velocities {
            let s = motion(fling(v), duration: flingSeconds)
            flingStats.append(s)
            all.append(s)
            Measure.pump(0.2)
        }
        let memScroll = (Measure.footprintKB() - mem0) / 1024
        if let idle0, let idle = driver.loom?.view.metrics {
            emit("idlePasses", Double(idle.idlePasses - idle0.idlePasses))
            emit("idleWorkMs", idle.idleWork - idle0.idleWork)
            emit("idlePassesOver2ms", Double(idle.idlePassesOver2ms - idle0.idlePassesOver2ms))
            emit("idlePassesOver4ms", Double(idle.idlePassesOver4ms - idle0.idlePassesOver4ms))
            emit("idleRealizeMs", idle.idleRealize - idle0.idleRealize)
            emit("idleLayoutMs", idle.idleLayout - idle0.idleLayout)
            emit("idleRenderMs", idle.idleRender - idle0.idleRender)
        }
        let memPeak = mode == .scrollGate ? Measure.footprintKB(peak: true) / 1024 : 0
        let secs = all.reduce(0) { $0 + $1.seconds }
        let hitch = all.reduce(0) { $0 + $1.hitchMs }
        emit("clockHz", 1 / frames.period)
        print("lb clock=\(frames.clock)")
        emit("hitchRatio", secs > 0 ? hitch / secs : 0)
        emit("hitchSteady", steady.seconds > 0 ? steady.hitchMs / steady.seconds : 0)
        let fsecs = flingStats.reduce(0) { $0 + $1.seconds }
        emit("hitchFling", fsecs > 0 ? flingStats.reduce(0) { $0 + $1.hitchMs } / fsecs : 0)
        emit("dropped", Double(all.reduce(0) { $0 + $1.dropped }))
        emit("droppedFling", Double(flingStats.reduce(0) { $0 + $1.dropped }))
        emit("frames", Double(all.reduce(0) { $0 + $1.frames }))
        emit("overBudget", Double(all.reduce(0) { $0 + $1.overBudget }))
        emit("lateWakes", Double(all.reduce(0) { $0 + $1.lateWakes }))
        emit("lateWakeMs", all.reduce(0) { $0 + $1.lateWakeMs })
        if ListBenchFrames.traceWaits {
            emit("mainQoSClass", Double(qos_class_self().rawValue))
            let waits = all.flatMap(\.offCPU).sorted()
            if !waits.isEmpty {
                emit("frameOffCPUTotalMs", waits.reduce(0, +))
                emit("frameOffCPUP99Ms", waits[Int(Double(waits.count) * 0.99)])
            }
        }
        emit("workP50", median(all.map { $0.workP50 }))
        emit("workP99", all.map { $0.workP99 }.max() ?? 0)
        emit("flingWorkP95", p95(flingStats.flatMap(\.work)))
        emit("flingIntervalP95", p95(flingStats.flatMap(\.intervals)) * 1000)
        emit("intervalP99", all.map { $0.intervalP99 }.max() ?? 0)
        emit("longestFrame", all.map { $0.longest }.max() ?? 0)
        emit("scrolledScreens", scrolled / Double(viewport))
        emit("mainCPUPerScreen", scrolled > 0 ? cpu / (scrolled / Double(viewport)) : 0)
        emit("memoryScroll", memScroll)
        if let report = bench.report { print("lb \(report())") }
        if mode == .scrollGate {
            emit("memoryPeak", memPeak)
            return
        }
        Measure.hold()

        Measure.pump(0.3)
        let stall = motion(fling(7000), duration: flingSeconds, stallAt: 0.25)
        let stallIndex = frames.frames.firstIndex { $0.end - $0.start > 0.15 } ?? 0
        let after = frames.stats(from: min(stallIndex + 1, max(0, frames.frames.count - 2)))
        var recovery = 0
        var calm = 0
        for f in frames.frames.dropFirst(stallIndex + 1) {
            if (f.end - f.start) > frames.period { recovery += 1; calm = 0 } else { calm += 1; if calm >= 3 { break } }
        }
        emit("stallHitch", stall.hitchMs)
        emit("stallAfterHitch", after.hitchMs)
        emit("stallCatchUp", frames.frames.count > stallIndex + 1 ? (frames.frames[stallIndex + 1].end - frames.frames[stallIndex + 1].start) * 1000 : 0)
        emit("stallRecoveryFrames", Double(recovery))
        emit("stallMoved", 0)

        Measure.pump(0.3)
        for _ in 0 ..< 400 {
            let before = driver.offset
            driver.scroll(by: -100_000 * set.direction)
            window.displayIfNeeded()
            Measure.finishPass()
            if driver.offset == before { break }
        }
        Measure.pump(0.5)
        let applied = bench.applied ?? bench.side.applied
        var opWall: [String: [Double]] = [:]
        var opMain: [String: [Double]] = [:]
        for _ in 0 ..< 5 {
            for op in bench.ops {
                let (sample, done) = Sample.take {
                    autoreleasepool {
                        op.run()
                        return Measure.spin(until: applied, timeout: 10)
                    }
                }
                if !done { print("lb opFailed=\(op.name)") }
                opWall[op.name, default: []].append(sample.wall)
                opMain[op.name, default: []].append(sample.main)
                Measure.pump(0.35)
            }
        }
        for op in bench.ops {
            emit("op.\(op.name)", median(opWall[op.name] ?? []))
            emit("opMain.\(op.name)", median(opMain[op.name] ?? []))
        }
        emit("memoryEnd", (Measure.footprintKB() - mem0) / 1024)
        emit("failed", 0)
    }

    static func run(names: [String], runs: Int, sides: [String], out: String?) {
        let exe = CommandLine.arguments[0]
        var table: [(set: ListBenchSet, values: [String: [String: Double]], notes: [String])] = []
        var clock = ""
        for name in names {
            guard let set = set(name) else { print("unknown set \(name)"); continue }
            var values: [String: [String: Double]] = [:]
            var notes: [String] = []
            for side in sides where side != "legacy" || set.legacy != nil {
                var collected: [String: [Double]] = [:]
                for _ in 0 ..< runs {
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: exe)
                    p.arguments = ["--listbench-side", name, side] + (set.name.hasPrefix("stickers") ? ["p250"] : [])
                    let pipe = Pipe()
                    p.standardOutput = pipe
                    p.standardError = FileHandle.nullDevice
                    try? p.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    p.waitUntilExit()
                    for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where line.hasPrefix("lb ") {
                        let kv = line.dropFirst(3).split(separator: "=", maxSplits: 1)
                        guard kv.count == 2 else { continue }
                        if let v = Double(kv[1]) {
                            collected[String(kv[0]), default: []].append(v)
                        } else if kv[0] == "clock" {
                            clock = String(kv[1])
                        } else {
                            notes.append("\(side) \(kv[0])=\(kv[1])")
                        }
                    }
                    if p.terminationStatus != 0 { notes.append("\(side) exit \(p.terminationStatus)") }
                }
                values[side] = collected.mapValues(median)
                print("listbench \(name) \(side): " + collected.keys.sorted().map { "\($0)=\(String(format: "%.2f", median(collected[$0]!)))" }.joined(separator: " "))
            }
            table.append((set, values, Array(Set(notes)).sorted()))
        }
        var md = "| Set | Side | Hitch ms/s (steady / fling) | Dropped (fling) | Frame work p50 / p99 ms | Longest ms | Main CPU ms / screen | Open to first frame ms | Ops ms (median) | Memory MB (open / scrolled) | 200 ms stall: after-hitch, catch-up ms, recovery frames |\n|---|---|---|---|---|---|---|---|---|---|---|\n"
        func f(_ v: Double?, _ digits: Int = 1) -> String { v.map { String(format: "%.\(digits)f", $0) } ?? "–" }
        for row in table {
            for side in sides {
                guard let v = row.values[side] else { continue }
                let ops = v.keys.filter { $0.hasPrefix("op.") }.sorted().map { "\($0.dropFirst(3)) \(f(v[$0], 2))" }.joined(separator: ", ")
                md += "| \(row.set.name) | \(side) | \(f(v["hitchRatio"])) (\(f(v["hitchSteady"])) / \(f(v["hitchFling"]))) | \(f(v["dropped"], 0)) (\(f(v["droppedFling"], 0))) | \(f(v["workP50"], 2)) / \(f(v["workP99"], 2)) | \(f(v["longestFrame"])) | \(f(v["mainCPUPerScreen"], 2)) | \(f(v["openFirstFrame"])) | \(ops.isEmpty ? "–" : ops) | \(f(v["memoryOpen"])) / \(f(v["memoryScroll"])) | \(f(v["stallAfterHitch"])), \(f(v["stallCatchUp"])), \(f(v["stallRecoveryFrames"], 0)) |\n"
            }
            if sides.count == 2, let a = row.values[sides[0]], let b = row.values[sides[1]] {
                func r(_ k: String) -> String {
                    guard let x = a[k], let y = b[k], x > 0.0001 else { return "–" }
                    return String(format: "%.2fx", y / x)
                }
                let ops = a.keys.filter { $0.hasPrefix("op.") }.sorted().map { "\($0.dropFirst(3)) \(r($0))" }.joined(separator: ", ")
                md += "| \(row.set.name) | loom/legacy | \(r("hitchRatio")) | \(r("dropped")) | \(r("workP50")) / \(r("workP99")) | \(r("longestFrame")) | \(r("mainCPUPerScreen")) | \(r("openFirstFrame")) | \(ops.isEmpty ? "–" : ops) | \(r("memoryOpen")) / \(r("memoryScroll")) | \(r("stallAfterHitch")), \(r("stallCatchUp")), – |\n"
            }
        }
        let header = "ListBench (\(clock), \(runs) run(s) per side, median; Release screen-lab, offscreen windows)\n\n"
        let notes = table.flatMap { row in row.notes.map { "- \(row.set.name): \($0)" } }.joined(separator: "\n")
        let text = header + md + (notes.isEmpty ? "" : "\n" + notes + "\n")
        print(text)
        if let out { try? text.write(toFile: out, atomically: true, encoding: .utf8) }
    }
}

let listBenchLog = OSLog(subsystem: "screen-lab", category: "listbench")

@inline(never) func listBenchMarkedFrame(_ body: () -> Void) {
    body()
}

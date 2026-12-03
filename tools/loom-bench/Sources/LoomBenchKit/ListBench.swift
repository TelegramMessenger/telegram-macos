import AppKit
import QuartzCore
import LoomCore
import LoomUI

final class ListBenchFrames: NSObject {
    struct Frame {
        var start: Double
        var timestamp: Double
        var target: Double
        var end: Double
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
            guard let self, self.pending else { return }
            self.pending = false
            self.frames[self.frames.count - 1].end = CACurrentMediaTime()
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
        if pending, !frames.isEmpty { frames[frames.count - 1].end = CACurrentMediaTime() }
        pending = false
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
        var n = 0.0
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

    private func tick(timestamp: Double, target: Double) {
        guard !finished, let step else { return }
        if pending, !frames.isEmpty { frames[frames.count - 1].end = CACurrentMediaTime() }
        let start = CACurrentMediaTime()
        frames.append(Frame(start: start, timestamp: timestamp, target: target, end: start))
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
        return s
    }
}

enum ListBench {
    static func emit(_ key: String, _ value: Double) {
        print("lb \(key)=\(value)")
    }

    static func runSide(_ scene: EngineScene) {
        Perf.boot()
        _ = scene.document()
        let window = Perf.window(scene.size, index: 0)
        Measure.pump(0.5)
        let mem0 = Measure.footprintKB()
        var made: BenchSide?
        let c0 = Measure.counters()
        let (open, ok) = Sample.take {
            autoreleasepool {
                let s = scene.open(frame: window.contentView!.bounds)
                made = s
                return Perf.show(s, in: window) && Measure.spin(until: { s.ready }, timeout: 60)
            }
        }
        guard ok, let bench = made else {
            print("lb failed=1")
            return
        }
        emit("openFirstFrame", open.wall)
        emit("openMainCPU", open.main)
        emit("openMInstr", Measure.counters().instructions - c0.instructions)
        Measure.pump(1.0)
        emit("memoryOpen", (Measure.footprintKB() - mem0) / 1024)

        let driver = ScrollDriver(root: bench.view)
        print("lb driver=\(driver.found ? "loom" : "none")")
        let frames = ListBenchFrames()
        let viewport = scene.size.height
        let decay = 0.998
        var scrolled = 0.0
        var cpu = 0.0
        var instr = 0.0
        var all: [ListBenchFrames.Stats] = []

        func motion(_ position: @escaping (Double) -> Double, duration: Double, stallAt: Double? = nil) -> ListBenchFrames.Stats {
            var t0 = -1.0
            var travelled = 0.0
            var stalled = false
            let cpu0 = Measure.mainCPU()
            let i0 = Measure.counters().instructions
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
                driver.scroll(by: CGFloat(dy) * scene.direction)
                return t < duration
            }
            cpu += Measure.mainCPU() - cpu0
            instr += Measure.counters().instructions - i0
            scrolled += abs(Double(driver.offset - offset0))
            return frames.stats()
        }

        let k = -1000 * log(decay)
        let fling: (Double) -> (Double) -> Double = { v0 in { t in v0 * (1 - exp(-k * t)) / k } }
        let flingSeconds = 2.2
        Measure.pump(0.3)
        let steady = motion({ t in 1500 * t }, duration: 2.5)
        all.append(steady)
        Measure.pump(0.3)
        var flingStats: [ListBenchFrames.Stats] = []
        for v in [7000.0, -7000.0, 7000.0, -7000.0] {
            let s = motion(fling(v), duration: flingSeconds)
            flingStats.append(s)
            all.append(s)
            Measure.pump(0.2)
        }
        let memScroll = (Measure.footprintKB() - mem0) / 1024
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
        emit("workP50", Measure.median(all.map { $0.workP50 }))
        emit("workP99", all.map { $0.workP99 }.max() ?? 0)
        emit("longestFrame", all.map { $0.longest }.max() ?? 0)
        emit("scrolledScreens", scrolled / Double(viewport))
        emit("mainCPUPerScreen", scrolled > 0 ? cpu / (scrolled / Double(viewport)) : 0)
        emit("mInstrPerScreen", scrolled > 0 ? instr / (scrolled / Double(viewport)) : 0)
        emit("memoryScroll", memScroll)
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

        Measure.pump(0.3)
        for _ in 0 ..< 400 {
            let before = driver.offset
            driver.scroll(by: -100_000 * scene.direction)
            window.displayIfNeeded()
            Measure.finishPass()
            if driver.offset == before { break }
        }
        Measure.pump(0.5)
        var opWall: [String: [Double]] = [:]
        var opMain: [String: [Double]] = [:]
        var opInstr: [String: [Double]] = [:]
        for _ in 0 ..< 5 {
            for op in bench.ops {
                let (sample, done) = Sample.take {
                    autoreleasepool {
                        op.run()
                        return Measure.spin(until: bench.applied, timeout: 10)
                    }
                }
                if !done { print("lb opFailed=\(op.name)") }
                opWall[op.name, default: []].append(sample.wall)
                opMain[op.name, default: []].append(sample.main)
                opInstr[op.name, default: []].append(sample.instructions)
                Measure.pump(0.35)
            }
        }
        for op in bench.ops {
            emit("op.\(op.name)", Measure.median(opWall[op.name] ?? []))
            emit("opMain.\(op.name)", Measure.median(opMain[op.name] ?? []))
            emit("opMInstr.\(op.name)", Measure.median(opInstr[op.name] ?? []))
        }
        emit("memoryEnd", (Measure.footprintKB() - mem0) / 1024)
        emit("failed", 0)
    }

    static func run(_ scenes: [EngineScene], runs: Int, executable: String, out: String?) {
        var clock = ""
        var md = "| Set | Hitch ms/s (steady / fling) | Dropped (fling) | Frame work p50 / p99 ms | Longest ms | Main CPU ms / screen | M instr / screen | Open ms (M instr) | Ops ms (M instr), median | Memory MB (open / scrolled) | 200 ms stall: after-hitch, catch-up ms, recovery frames |\n|---|---|---|---|---|---|---|---|---|---|---|\n"
        func f(_ v: Double?, _ digits: Int = 1) -> String { v.map { String(format: "%.\(digits)f", $0) } ?? "–" }
        var notes: [String] = []
        for scene in scenes {
            var collected: [String: [Double]] = [:]
            for _ in 0 ..< runs {
                for line in Perf.subprocess(executable, ["--listbench-side", scene.name]).split(separator: "\n") where line.hasPrefix("lb ") {
                    let kv = line.dropFirst(3).split(separator: "=", maxSplits: 1)
                    guard kv.count == 2 else { continue }
                    if let v = Double(kv[1]) { collected[String(kv[0]), default: []].append(v) } else if kv[0] == "clock" { clock = String(kv[1]) } else { notes.append("\(scene.name) \(kv[0])=\(kv[1])") }
                }
            }
            let v = collected.mapValues(Measure.median)
            print("listbench \(scene.name) loom: " + v.keys.sorted().map { "\($0)=\(String(format: "%.3f", v[$0]!))" }.joined(separator: " "))
            let ops = v.keys.filter { $0.hasPrefix("op.") }.sorted().map { k -> String in
                let name = String(k.dropFirst(3))
                return "\(name) \(f(v[k], 2)) (\(f(v["opMInstr.\(name)"], 2)))"
            }.joined(separator: ", ")
            md += "| \(scene.name) | \(f(v["hitchRatio"])) (\(f(v["hitchSteady"])) / \(f(v["hitchFling"]))) | \(f(v["dropped"], 0)) (\(f(v["droppedFling"], 0))) | \(f(v["workP50"], 2)) / \(f(v["workP99"], 2)) | \(f(v["longestFrame"])) | \(f(v["mainCPUPerScreen"], 2)) | \(f(v["mInstrPerScreen"], 2)) | \(f(v["openFirstFrame"])) (\(f(v["openMInstr"], 1))) | \(ops.isEmpty ? "–" : ops) | \(f(v["memoryOpen"])) / \(f(v["memoryScroll"])) | \(f(v["stallAfterHitch"])), \(f(v["stallCatchUp"])), \(f(v["stallRecoveryFrames"], 0)) |\n"
        }
        let text = "ListBench, Loom only (\(clock), \(runs) run(s), median; Release loom-bench, offscreen windows, load \(String(format: "%.1f", Perf.loadavg()[0])))\n\n" + md + (notes.isEmpty ? "" : "\n" + Set(notes).sorted().map { "- \($0)" }.joined(separator: "\n") + "\n")
        print(text)
        if let out { try? text.write(toFile: out, atomically: true, encoding: .utf8) }
    }
}

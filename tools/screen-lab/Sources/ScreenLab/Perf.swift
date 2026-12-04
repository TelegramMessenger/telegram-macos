import AppKit
import TGUIKit
import TelegramTheme
import LoomUI

enum Measure {
    static func footprintKB(peak: Bool = false) -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return (peak ? Double(info.ledger_phys_footprint_peak) : Double(info.phys_footprint)) / 1024
    }

    static func processCPU() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1000 + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1000
    }

    static func mainCPU() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000 }

    static func processInstructions() -> Double? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? Double(info.ri_instructions) / 1e6 : nil
    }

    struct Wakeups {
        let interrupt: Int
        let platformIdle: Int
        let timerBins: Int

        static func - (lhs: Wakeups, rhs: Wakeups) -> Wakeups {
            Wakeups(interrupt: lhs.interrupt - rhs.interrupt, platformIdle: lhs.platformIdle - rhs.platformIdle, timerBins: lhs.timerBins - rhs.timerBins)
        }
    }

    static func wakeups() -> Wakeups? {
        var info = task_power_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_power_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO), $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return nil }
        return Wakeups(interrupt: Int(info.task_interrupt_wakeups), platformIdle: Int(info.task_platform_idle_wakeups),
                       timerBins: Int(info.task_timer_wakeups_bin_1) + Int(info.task_timer_wakeups_bin_2))
    }

    private(set) static var labFlushCommits = 0

    private typealias SelfCounts = @convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32
    private static let selfCounts: SelfCounts? = dlopen(nil, RTLD_NOW).flatMap { dlsym($0, "thread_selfcounts") }.map { unsafeBitCast($0, to: SelfCounts.self) }

    static func counters() -> (instructions: Double, cycles: Double) {
        guard let f = selfCounts else { return (0, 0) }
        var buf: (UInt64, UInt64) = (0, 0)
        let r = withUnsafeMutableBytes(of: &buf) { f(1, $0.baseAddress!, 16) }
        return r == 0 ? (Double(buf.0) / 1e6, Double(buf.1) / 1e6) : (0, 0)
    }

    static func heapBytes() -> Int {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return stats.size_in_use
    }

    static func layers(_ l: CALayer?) -> Int { l.map { 1 + ($0.sublayers ?? []).reduce(0) { $0 + layers($1) } } ?? 0 }
    static func views(_ v: NSView?) -> Int { v.map { 1 + $0.subviews.reduce(0) { $0 + views($1) } } ?? 0 }

    static func hold() {
        guard let s = ProcessInfo.processInfo.environment["SCREENLAB_HOLD"], let seconds = Double(s) else { return }
        print("hold \(getpid())")
        fflush(stdout)
        pump(seconds)
    }

    static func pump(_ seconds: Double) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    static func finishPass() {
        RunLoop.current.run(mode: .default, before: Date.distantPast)
        let commits = CACommitCounter.read()
        CATransaction.flush()
        labFlushCommits += CACommitCounter.commits(since: commits) ?? 0
    }

    static func spin(until done: () -> Bool, timeout: Double = 5) -> Bool {
        let limit = Date().addingTimeInterval(timeout)
        while !done() {
            if Date() > limit { return false }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.001))
        }
        return true
    }
}

struct Sample {
    var wall = 0.0, main = 0.0, process = 0.0, instructions = 0.0, cycles = 0.0

    static func take(_ body: () -> Bool) -> (Sample, Bool) {
        let t = CACurrentMediaTime(), m = Measure.mainCPU(), p = Measure.processCPU(), c = Measure.counters()
        let ok = body()
        Measure.finishPass()
        let c1 = Measure.counters()
        return (Sample(wall: (CACurrentMediaTime() - t) * 1000, main: Measure.mainCPU() - m, process: Measure.processCPU() - p, instructions: c1.instructions - c.instructions, cycles: c1.cycles - c.cycles), ok)
    }

    static var traceIterations = ProcessInfo.processInfo.environment["SCREENLAB_ITER"] != nil

    static func settle(_ seconds: Double) -> Sample {
        var obs: CFRunLoopObserver?
        var log: [String] = []
        if traceIterations {
            var last = Measure.counters().instructions
            var lastActivity = ""
            obs = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.allActivities.rawValue, true, Int.max) { _, act in
                let now = Measure.counters().instructions
                let name: String
                switch act {
                case .entry: name = "entry"
                case .beforeTimers: name = "timers"
                case .beforeSources: name = "sources"
                case .beforeWaiting: name = "wait"
                case .afterWaiting: name = "woke"
                case .exit: name = "exit"
                default: name = "?"
                }
                let d = (now - last) * 1000
                if d > 3 { log.append(String(format: "%@->%@ %.0fK", lastActivity, name, d)) }
                last = now
                lastActivity = name
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), obs, .commonModes)
        }
        defer {
            if let obs { CFRunLoopRemoveObserver(CFRunLoopGetMain(), obs, .commonModes); print("iter " + log.joined(separator: ", ")) }
        }
        let m = Measure.mainCPU(), p = Measure.processCPU(), c = Measure.counters()
        Measure.pump(seconds)
        let c1 = Measure.counters()
        return Sample(main: Measure.mainCPU() - m, process: Measure.processCPU() - p, instructions: c1.instructions - c.instructions, cycles: c1.cycles - c.cycles)
    }

    static func + (a: Sample, b: Sample) -> Sample {
        Sample(wall: a.wall + b.wall, main: a.main + b.main, process: a.process + b.process, instructions: a.instructions + b.instructions, cycles: a.cycles + b.cycles)
    }

    func scaled(_ k: Double) -> Sample {
        Sample(wall: wall * k, main: main * k, process: process * k, instructions: instructions * k, cycles: cycles * k)
    }
}

struct EventMeter {
    struct Costs {
        let processMInstr: Double?
        let caCommits: Int?
        let labCommits: Int

        var fields: String {
            "processMInstr=\(processMInstr.map { String($0) } ?? "unavailable") caCommits=\(caCommits.map(String.init) ?? "unavailable") labCommits=\(labCommits)"
        }
    }

    private let process = Measure.processInstructions()
    private let commits = CACommitCounter.read()
    private let labCommits = Measure.labFlushCommits

    func finish() -> Costs {
        let lab = Measure.labFlushCommits - labCommits
        let processEnd = Measure.processInstructions()
        return Costs(processMInstr: process.flatMap { start in processEnd.map { $0 - start } },
                     caCommits: CACommitCounter.commits(since: commits).map { $0 - lab }, labCommits: lab)
    }
}

enum PerfSide {
    static func window(_ size: NSSize, index: Int) -> Window {
        let window = Window(contentRect: NSRect(origin: NSMakePoint(-12000 + CGFloat(index) * (size.width + 20), -12000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        if ProcessInfo.processInfo.environment["SCREENLAB_PLAY"] == "1" {
            window._canBecomeKey = false
            LoomView.framesIgnoreOcclusion = true
        }
        window.backgroundColor = theme.colors.background
        window.contentView = View(frame: NSRect(origin: .zero, size: size))
        window.orderFrontRegardless()
        return window
    }

    static func show(_ side: ScreenSide, in window: Window) -> Bool {
        if let modal = side.controller as? ModalViewController {
            showModal(with: modal, for: window)
        } else if side.usesNavigation {
            let root = ViewController()
            let navigation = side.navigationFactory?(window) ?? MajorNavigationController(ViewController.self, root, window)
            side.navigation = navigation
            navigation.loadViewIfNeeded(window.contentView!.bounds)
            navigation.view.frame = window.contentView!.bounds
            window.contentView!.addSubview(navigation.view)
            navigation.viewWillAppear(false)
            navigation.viewDidAppear(false)
            navigation.push(side.controller, false)
        } else {
            side.controller.loadViewIfNeeded(window.contentView!.bounds)
            let view = side.controller.view
            view.frame = window.contentView!.bounds
            window.contentView!.addSubview(view)
        }
        return Measure.spin(until: { side.content.view.window != nil })
    }

    static func close(_ side: ScreenSide) {
        if let modal = side.controller as? ModalViewController {
            modal.close(animationType: .common)
        } else if let navigation = side.navigation {
            navigation.back(animated: false)
            navigation.viewWillDisappear(false)
            navigation.viewDidDisappear(false)
            navigation.view.removeFromSuperview()
            side.navigation = nil
        } else {
            side.controller.view.removeFromSuperview()
        }
    }

    static func loop(scene: ScreenScene, variant: String, side name: String, count: Int) {
        Bootstrap.install()
        _ = LabLoom.environment
        scene.prepare()
        let w = window(scene.windowSize, index: 0)
        Measure.pump(0.3)
        guard let make = name == "legacy" ? scene.legacy : scene.loom else { print("loop: \(scene.name) has no \(name) side"); exit(1) }
        let s = make(variant)
        guard show(s, in: w), Measure.spin(until: s.ready) else { print("loop: not ready"); exit(1) }
        Measure.pump(0.5)
        var samples: [Double] = []
        var walls: [Double] = []
        let wait = Double(ProcessInfo.processInfo.environment["SCREENLAB_LOOP_PAUSE"] ?? "") ?? 0
        for _ in 0 ..< count {
            let (sample, ok) = Sample.take {
                autoreleasepool {
                    s.update()
                    return Measure.spin(until: s.applied)
                }
            }
            if !ok { print("loop: update not applied"); exit(1) }
            samples.append(sample.instructions)
            walls.append(sample.wall)
            if wait > 0 { Measure.pump(wait) }
        }
        let sorted = samples.sorted()
        let wall = walls.sorted()
        print(String(format: "loop %@ %@ %@: median %.3f M instr, p10 %.3f, p90 %.3f; wall median %.3f ms, p90 %.3f; n %d", scene.name, variant, name, sorted[sorted.count / 2], sorted[sorted.count / 10], sorted[sorted.count * 9 / 10], wall[wall.count / 2], wall[wall.count * 9 / 10], count))
    }

    static func run(scene: ScreenScene, side name: String, variant: String, count: Int, warm: Bool) {
        Bootstrap.install()
        _ = LabLoom.environment
        scene.prepare()
        guard let make = name == "legacy" ? scene.legacy : scene.loom else { print("perf: \(scene.name) has no \(name) side"); exit(1) }
        let other = (name == "legacy" ? scene.loom : scene.legacy) ?? make
        let windows = (0..<count).map { window(scene.windowSize, index: $0) }
        Measure.pump(0.5)
        if warm {
            let w = window(scene.windowSize, index: count)
            autoreleasepool {
                let s = other(variant)
                _ = show(s, in: w)
                CATransaction.flush()
                Measure.pump(0.5)
                close(s)
            }
            Measure.pump(0.5)
            w.orderOut(nil)
        }
        if scene.prebuild(name, variant, windows) {
            CATransaction.flush()
            Measure.pump(0.5)
        }
        let root: (Window) -> NSView? = { $0.contentView?.superview ?? $0.contentView }
        let layers0 = windows.reduce(0) { $0 + Measure.layers(root($1)?.layer) }
        let views0 = windows.reduce(0) { $0 + Measure.views(root($1)) }
        let mem0 = Measure.footprintKB()
        var sides: [ScreenSide] = []
        var first = Sample(), rest = Sample(), firstSettle = Sample(), restSettle = Sample()
        var failed = false
        var memFirst = mem0
        for (i, w) in windows.enumerated() {
            var opened: ScreenSide?
            let (sample, ok) = Sample.take {
                autoreleasepool {
                    let s = make(variant)
                    opened = s
                    return show(s, in: w) && Measure.spin(until: s.ready)
                }
            }
            if !ok { failed = true }
            sides.append(opened!)
            let settle = Sample.settle(0.5)
            if i == 0 {
                first = sample
                firstSettle = settle
                Measure.pump(0.5)
                memFirst = Measure.footprintKB()
            } else {
                rest = rest + sample
                restSettle = restSettle + settle
            }
        }
        Measure.pump(0.5)
        if !sides.allSatisfy({ $0.beforeMemory?() ?? true }) {
            failed = true
            print("perf beforeMemory=0")
        }
        let memoryFirst = memFirst - mem0
        let memory = count > 1 ? (Measure.footprintKB() - memFirst) / Double(count - 1) : memoryFirst
        Measure.hold()
        let layers = Double(windows.reduce(0) { $0 + Measure.layers(root($1)?.layer) } - layers0) / Double(count)
        let views = Double(windows.reduce(0) { $0 + Measure.views(root($1)) } - views0) / Double(count)
        let contentLayers = Double(Measure.layers(sides[0].content.view.layer))
        let contentViews = Double(Measure.views(sides[0].content.view))
        let idle = Sample.settle(2)
        var update = Sample(), after = Sample()
        for s in sides {
            let (sample, ok) = Sample.take {
                autoreleasepool {
                    s.update()
                    return Measure.spin(until: s.applied)
                }
            }
            if !ok { failed = true }
            if ProcessInfo.processInfo.environment["SCREENLAB_EACH"] != nil { print(String(format: "each %.4f", sample.instructions)) }
            update = update + sample
            after = after + Sample.settle(0.5)
            Measure.pump(0.5)
        }
        update = update.scaled(1 / Double(count))
        after = after.scaled(1 / Double(count))
        var weak: [() -> Bool] = []
        for s in sides {
            weak.append({ [weak controller = s.controller, weak content = s.content] in controller == nil && content == nil })
        }
        for s in sides {
            autoreleasepool { close(s) }
        }
        sides.removeAll()
        Measure.pump(0.5)
        for w in windows {
            w.contentView?.subviews.forEach { $0.removeFromSuperview() }
            w.orderOut(nil)
        }
        Measure.pump(0.5)
        let released = weak.filter { $0() }.count

        var out: [(String, Double)] = [
            ("openFirst", first.wall), ("openFirstMainCPU", first.main), ("openFirstMInstr", first.instructions),
            ("settleFirstMainCPU", firstSettle.main), ("settleFirstMInstr", firstSettle.instructions),
        ]
        if count > 1 {
            let k = 1 / Double(count - 1)
            out += [("open", rest.wall * k), ("openMainCPU", rest.main * k), ("openCPU", rest.process * k), ("openMInstr", rest.instructions * k), ("openMCycles", rest.cycles * k),
                    ("settleMainCPU", restSettle.main * k), ("settleCPU", restSettle.process * k), ("settleMInstr", restSettle.instructions * k)]
        }
        out += [
            ("update", update.wall), ("updateMainCPU", update.main), ("updateCPU", update.process), ("updateMInstr", update.instructions), ("updateMCycles", update.cycles),
            ("afterMainCPU", after.main), ("afterCPU", after.process), ("afterMInstr", after.instructions),
            ("memoryFirst", memoryFirst), ("memory", memory), ("layers", layers), ("views", views), ("contentLayers", contentLayers), ("contentViews", contentViews),
            ("idleCPU", idle.process), ("released", Double(released) / Double(count)), ("failed", failed ? 1 : 0),
        ]
        for (k, v) in out { print("perf \(k)=\(v)") }
    }
}

@available(macOS 14.0, *)
final class LiveScroll: NSObject {
    private let side: ScreenSide
    private let speed: CGFloat
    private let duration: Double
    private var direction: CGFloat = 1
    var distance: CGFloat = 0
    var maxGap: CFTimeInterval {
        guard stamps.count > 1 else { return 0 }
        return (1 ..< stamps.count).map { stamps[$0] - stamps[$0 - 1] }.max() ?? 0
    }
    private var last: CFTimeInterval = 0
    private var start: CFTimeInterval = 0
    private var frameTimes: [Double] = []
    private var stamps: [CFTimeInterval] = []
    private var interval: CFTimeInterval = 1.0 / 60
    private var link: CADisplayLink?
    var done = false

    init(side: ScreenSide, speed: CGFloat, duration: Double) {
        self.side = side
        self.speed = speed
        self.duration = duration
    }

    func begin(on view: NSView) {
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        if start == 0 {
            start = link.timestamp
            last = link.timestamp
            return
        }
        interval = link.duration > 0 ? link.duration : interval
        stamps.append(link.timestamp)
        let dt = link.timestamp - last
        last = link.timestamp
        let t0 = Measure.mainCPU()
        let dy = speed * CGFloat(dt) * direction
        if side.scrollBy?(dy) != true {
            direction = -direction
            _ = side.scrollBy?(-dy)
        }
        distance += abs(dy)
        CATransaction.flush()
        frameTimes.append(Measure.mainCPU() - t0)
        if link.timestamp - start >= duration {
            link.invalidate()
            self.link = nil
            done = true
        }
    }

    func report() -> (frames: Int, dropped: Int, mainMedian: Double, mainP95: Double, mainMax: Double, mainTotal: Double) {
        var dropped = 0
        for i in 1 ..< max(1, stamps.count) {
            let gap = stamps[i] - stamps[i - 1]
            let missed = Int((gap / interval).rounded()) - 1
            if missed > 0 { dropped += missed }
        }
        let s = frameTimes.sorted()
        guard !s.isEmpty else { return (0, 0, 0, 0, 0, 0) }
        return (s.count, dropped, s[s.count / 2], s[min(s.count - 1, s.count * 95 / 100)], s.last!, s.reduce(0, +))
    }
}

final class LiveFlag: @unchecked Sendable { var value = false }
let liveDone = LiveFlag()

enum LiveBench {
    static func run(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        try? p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static func windowServerCPU() -> Double {
        guard let line = run("/bin/ps", ["-axo", "pid=,comm="]).split(separator: "\n").first(where: { $0.hasSuffix("/WindowServer") }), let pid = line.split(separator: " ").first else { return 0 }
        let t = run("/bin/ps", ["-o", "time=", "-p", String(pid)]).trimmingCharacters(in: .whitespacesAndNewlines)
        var seconds = 0.0
        for v in t.split(separator: ":") { seconds = seconds * 60 + (Double(v) ?? 0) }
        return seconds * 1000
    }

    static func gpuUtilization() -> Double {
        let out = run("/usr/sbin/ioreg", ["-r", "-d", "1", "-c", "IOAccelerator"])
        guard let r = out.range(of: "\"Device Utilization %\"=") else { return 0 }
        return Double(out[r.upperBound...].prefix { $0.isNumber }) ?? 0
    }

    static func count(_ view: NSView, _ matches: (NSView) -> Bool) -> Int {
        (matches(view) ? 1 : 0) + view.subviews.reduce(0) { $0 + count($1, matches) }
    }

    static func backdrops(_ layer: CALayer) -> Int {
        (NSStringFromClass(type(of: layer)).contains("Backdrop") ? 1 : 0) + (layer.sublayers ?? []).reduce(0) { $0 + backdrops($1) }
    }

    static func emitters(_ layer: CALayer) -> Int {
        ((layer is CAEmitterLayer && (layer as! CAEmitterLayer).birthRate > 0 && !layer.isHidden) ? 1 : 0) + (layer.sublayers ?? []).reduce(0) { $0 + emitters($1) }
    }

    @available(macOS 14.0, *)
    static func run(scene: ScreenScene, variant: String, side name: String, seconds: Double, speed: CGFloat) {
        Bootstrap.install()
        _ = LabLoom.environment
        scene.prepare()
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSMakeSize(scene.windowSize.width, min(scene.windowSize.height, screen.height - 40))
        let window = Window(contentRect: NSRect(origin: NSMakePoint(screen.maxX - size.width - 20, screen.minY + 20), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = theme.colors.background
        window.contentView = View(frame: NSRect(origin: .zero, size: size))
        window.level = .floating
        window.orderFrontRegardless()
        Measure.pump(0.3)
        guard let make = name == "legacy" ? scene.legacy : scene.loom else { print("live: \(scene.name) has no \(name) side"); exit(1) }
        let s = make(variant)
        guard PerfSide.show(s, in: window), Measure.spin(until: s.ready), s.scrollBy != nil else { print("live: not ready"); exit(1) }
        Measure.pump(1.0)
        let root = window.contentView!.superview ?? window.contentView!
        func census(_ label: String) {
            let glass = count(root) { NSStringFromClass(type(of: $0)).contains("GlassEffectView") && !NSStringFromClass(type(of: $0)).contains("Container") }
            let containers = count(root) { NSStringFromClass(type(of: $0)).contains("GlassEffectContainer") }
            print("live census \(label): glassViews=\(glass) glassContainers=\(containers) activeEmitters=\(emitters(root.layer!)) backdropLayers=\(backdrops(root.layer!)) layers=\(Measure.layers(root.layer)) views=\(Measure.views(root))")
        }
        census("before")
        if let shot = ProcessInfo.processInfo.environment["SCREENLAB_LIVE_SHOT"] {
            _ = run("/usr/sbin/screencapture", ["-x", "-o", "-l", String(window.windowNumber), shot])
        }
        if ProcessInfo.processInfo.environment["SCREENLAB_LAYER_CLASSES"] != nil {
            var hist: [String: Int] = [:]
            func walk(_ l: CALayer) { hist[NSStringFromClass(type(of: l)), default: 0] += 1; l.sublayers?.forEach(walk) }
            walk(root.layer!)
            for (k, v) in hist.sorted(by: { $0.value > $1.value }) where v > 1 { print("live layer \(k) \(v)") }
        }
        let ws0 = windowServerCPU(), p0 = Measure.processCPU(), w0 = CACurrentMediaTime(), m0 = Measure.mainCPU()
        let live = LiveScroll(side: s, speed: speed, duration: seconds)
        var gpu: [Double] = []
        let sampling = DispatchGroup()
        sampling.enter()
        DispatchQueue.global().async {
            while !liveDone.value { gpu.append(gpuUtilization()); usleep(100_000) }
            sampling.leave()
        }
        live.begin(on: window.contentView!)
        _ = Measure.spin(until: { live.done }, timeout: seconds + 10)
        liveDone.value = true
        sampling.wait()
        let wall = CACurrentMediaTime() - w0
        let ws = windowServerCPU() - ws0, proc = Measure.processCPU() - p0, mainAll = Measure.mainCPU() - m0
        census("after")
        if let shot = ProcessInfo.processInfo.environment["SCREENLAB_LIVE_SHOT_AFTER"] {
            _ = run("/usr/sbin/screencapture", ["-x", "-o", "-l", String(window.windowNumber), shot])
        }
        let r = live.report()
        print(String(format: "live %@ %@ %@: frames %d dropped %d; main/frame median %.3f p95 %.3f max %.3f ms; main total %.1f ms (whole run %.0f ms, max gap %.1f ms); process CPU %.0f ms/s; WindowServer CPU %.0f ms/s; GPU utilization mean %.1f%% (%d samples); scrolled %.0f pt", scene.name, variant, name, r.frames, r.dropped, r.mainMedian, r.mainP95, r.mainMax, r.mainTotal, mainAll, live.maxGap * 1000, proc / wall, ws / wall, gpu.isEmpty ? 0 : gpu.reduce(0, +) / Double(gpu.count), gpu.count, live.distance))
        PerfSide.close(s)
        window.orderOut(nil)
    }
}

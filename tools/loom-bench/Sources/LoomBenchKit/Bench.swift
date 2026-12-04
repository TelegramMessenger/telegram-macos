import AppKit
import QuartzCore
import LoomCore
import LoomUI

public enum LoomBenchMain {
    static let usage = """
    loom-bench: Release engine benchmarks that link only packages/Loom (no TGUIKit, TelegramCore or feature packages)
      tools/loom-bench/build.sh
      loom-bench list
      loom-bench <scene>|all [--runs 5] [--count 10]                (open, settle, update: medians of --perf runs, one process each)
      loom-bench --perf <scene> <count>                             (one process: open <count> windows, update each; deterministic main-thread instructions)
      loom-bench --loop <scene> <updates>                           (median main-thread instructions per update)
      loom-bench --scroll <scene> [--steps 400] [--step 37]         (fixed-step scroll through the list; instructions per screen)
      loom-bench --glide-lab [scenario…|all]                         (replays synthetic trackpad and wheel streams with system momentum into Loom on screen; per display frame offset against the AppKit momentum path, coast after the lift, smoothness, overscroll and commits; GLIDE_TARGETS=appkit,loom, GLIDE_SCENE=<bench scene>, GLIDE_DUMP=1 prints the curves)
      loom-bench --wheel <scene>                                    (on-screen trackpad wheel events at LOOMBENCH_WHEEL_HZ through the frame clock; LOOMBENCH_WHEEL_VELOCITY pt/s, LOOMBENCH_WHEEL_FLING=1 for momentum; CA commits per frame. Flings: LOOMBENCH_WHEEL_STALL_MS/_STALL_AT sleep the main thread, LOOMBENCH_WHEEL_TOUCH_AT touches down, LOOMBENCH_WHEEL_DECAY sets the momentum decay per ms (0.998), LOOMBENCH_WHEEL_LOOKAHEAD the seconds of the glide path whose rows are created ahead (0.25), LOOMBENCH_WHEEL_SAMPLE=0 drops the background presentation sampler that reports frozen frames, error against the 0.998/ms curve and distance)
      loom-bench --resize <scene> [--steps 120]                     (live resize, width -2 pt per step and back; instructions per step; LOOMBENCH_RESIZE_LIVE=0 resizes without a live resize, LOOMBENCH_RESIZE_STEP=<pt>)
      loom-bench --styles [--unique] [--plain <n>] [--unshared]     (10 runtimes of 40 rows x 10 styled rects, or rects with n plain constants: instructions per open, static style sharing on or off)
      loom-bench --listbench <scene>...|all [--runs 1] [--out <file>]   (frame-clocked flings, hitches, stall recovery, ops; LISTBENCH_TIMER=1 LISTBENCH_FPS=120)
    LOOMBENCH_PREPARE=1 builds every pushed record off the main thread; LOOMBENCH_HOLD=<s> pauses at the measured point.
    LOOMBENCH_SETTLE=1 waits for text warming, shaping and rasterization after every --scroll step, so the main thread sees the same work in every run.
    LOOMBENCH_PREFETCH_SLICE=<s> sets the views' prefetch time slice (a large value makes --scroll independent of machine load).
    """

    public static var subprocessPrefix: [String] = []

    public static func run(_ args: [String], executable: String) {
        setvbuf(stdout, nil, _IOLBF, 0)
        func option(_ name: String) -> String? {
            args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        }
        func scene(_ name: String) -> EngineScene {
            guard let s = EngineScenes.named(name) else {
                print("unknown scene \(name); scenes: \(EngineScenes.all.map { $0.name }.joined(separator: ", "))")
                exit(1)
            }
            return s
        }
        func names(after i: Int) -> [String] {
            let list = args.dropFirst(i + 1).prefix { !$0.hasPrefix("-") }.map { String($0) }
            return list.isEmpty || list == ["all"] ? EngineScenes.all.map { $0.name } : list
        }
        if args.first == "--styles" {
            StyleBench.run(shared: !args.contains("--unshared"), unique: args.contains("--unique"), plainConstants: Int(option("--plain") ?? "") ?? 0)
            exit(0)
        }
        if let i = args.firstIndex(of: "--perf"), i + 2 < args.count {
            Perf.run(scene(args[i + 1]), count: Int(args[i + 2]) ?? 10)
            exit(0)
        }
        if let i = args.firstIndex(of: "--loop"), i + 2 < args.count {
            Perf.loop(scene(args[i + 1]), count: Int(args[i + 2]) ?? 100)
            exit(0)
        }
        if let i = args.firstIndex(of: "--scroll"), i + 1 < args.count {
            Perf.scroll(scene(args[i + 1]), steps: Int(option("--steps") ?? "") ?? 400, step: CGFloat(Double(option("--step") ?? "") ?? 37))
            exit(0)
        }
        if let i = args.firstIndex(of: "--glide-lab") {
            GlideLab.run(Array(args[(i + 1)...]))
            exit(0)
        }
        if let i = args.firstIndex(of: "--wheel"), i + 1 < args.count {
            Wheel.run(scene(args[i + 1]))
            exit(0)
        }
        if let i = args.firstIndex(of: "--resize"), i + 1 < args.count {
            Perf.resize(scene(args[i + 1]), steps: Int(option("--steps") ?? "") ?? 120)
            exit(0)
        }
        if let i = args.firstIndex(of: "--listbench-side"), i + 1 < args.count {
            ListBench.runSide(scene(args[i + 1]))
            exit(0)
        }
        if let i = args.firstIndex(of: "--listbench") {
            ListBench.run(names(after: i).map(scene), runs: Int(option("--runs") ?? "") ?? 1, executable: executable, out: option("--out"))
            exit(0)
        }
        guard let first = args.first, !first.hasPrefix("-") else {
            print(usage)
            exit(1)
        }
        if first == "list" {
            for s in EngineScenes.all { print("\(s.name): \(s.summary)") }
            exit(0)
        }
        let selected = first == "all" ? EngineScenes.all : [scene(first)]
        for s in selected {
            Perf.report(s, runs: Int(option("--runs") ?? "") ?? 5, count: Int(option("--count") ?? "") ?? 10, executable: executable)
        }
        exit(0)
    }
}

enum Perf {
    static func window(_ size: NSSize, index: Int) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: NSMakePoint(-12000 + CGFloat(index) * (size.width + 20), -12000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        window.backgroundColor = .white
        window.contentView = NSView(frame: NSRect(origin: .zero, size: size))
        window.orderFrontRegardless()
        return window
    }

    static func show(_ side: BenchSide, in window: NSWindow) -> Bool {
        side.view.frame = window.contentView!.bounds
        window.contentView!.addSubview(side.view)
        return Measure.spin(until: { side.view.window != nil })
    }

    static func boot() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
    }

    static func run(_ scene: EngineScene, count: Int) {
        boot()
        _ = scene.document()
        let windows = (0 ..< count).map { window(scene.size, index: $0) }
        Measure.pump(0.5)
        let root: (NSWindow) -> NSView? = { $0.contentView?.superview ?? $0.contentView }
        let layers0 = windows.reduce(0) { $0 + Measure.layers(root($1)?.layer) }
        let views0 = windows.reduce(0) { $0 + Measure.views(root($1)) }
        let mem0 = Measure.footprintKB()
        let malloc0 = Measure.mallocKB()
        var sides: [BenchSide] = []
        var first = Sample(), rest = Sample(), firstSettle = Sample(), restSettle = Sample()
        var failed = false
        var memFirst = mem0
        for (i, w) in windows.enumerated() {
            var opened: BenchSide?
            let (sample, ok) = Sample.take {
                autoreleasepool {
                    let s = scene.open(frame: w.contentView!.bounds)
                    opened = s
                    return show(s, in: w) && Measure.spin(until: { s.ready })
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
        let memoryFirst = memFirst - mem0
        let memory = count > 1 ? (Measure.footprintKB() - memFirst) / Double(count - 1) : memoryFirst
        let mallocOpen = (Measure.mallocKB() - malloc0) / Double(count)
        Measure.hold()
        let layers = Double(windows.reduce(0) { $0 + Measure.layers(root($1)?.layer) } - layers0) / Double(count)
        let views = Double(windows.reduce(0) { $0 + Measure.views(root($1)) } - views0) / Double(count)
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
            update = update + sample
            after = after + Sample.settle(0.5)
            Measure.pump(0.5)
        }
        update = update.scaled(1 / Double(count))
        after = after.scaled(1 / Double(count))
        var weak: [() -> Bool] = []
        for s in sides { weak.append({ [weak view = s.view] in view == nil }) }
        for s in sides { autoreleasepool { s.view.removeFromSuperview() } }
        sides.removeAll()
        Measure.pump(0.5)
        for w in windows { w.orderOut(nil) }
        Measure.pump(0.5)
        let released = weak.filter { $0() }.count
        let retained = Measure.footprintKB() - mem0
        let mallocRetained = Measure.mallocKB() - malloc0
        var out: [(String, Double)] = [
            ("openFirst", first.wall), ("openFirstMainCPU", first.main), ("openFirstMInstr", first.instructions), ("settleFirstMainCPU", firstSettle.main),
        ]
        if count > 1 {
            let k = 1 / Double(count - 1)
            out += [("open", rest.wall * k), ("openMainCPU", rest.main * k), ("openCPU", rest.process * k), ("openMInstr", rest.instructions * k), ("openMCycles", rest.cycles * k),
                    ("settleMainCPU", restSettle.main * k), ("settleCPU", restSettle.process * k), ("settleMInstr", restSettle.instructions * k)]
        }
        out += [
            ("update", update.wall), ("updateMainCPU", update.main), ("updateCPU", update.process), ("updateMInstr", update.instructions), ("updateMCycles", update.cycles),
            ("afterMainCPU", after.main), ("afterCPU", after.process), ("afterMInstr", after.instructions),
            ("memoryFirst", memoryFirst), ("memory", memory), ("layers", layers), ("views", views),
            ("idleCPU", idle.process), ("idleMInstr", idle.instructions), ("released", Double(released) / Double(count)), ("retainedAfterClose", retained), ("mallocPerWindow", mallocOpen), ("mallocAfterClose", mallocRetained), ("failed", failed ? 1 : 0),
        ]
        for (k, v) in out { print("perf \(k)=\(v)") }
    }

    static func report(_ scene: EngineScene, runs: Int, count: Int, executable: String) {
        var collected: [String: [Double]] = [:]
        for _ in 0 ..< runs {
            for line in subprocess(executable, ["--perf", scene.name, String(count)]).split(separator: "\n") where line.hasPrefix("perf ") {
                let kv = line.dropFirst(5).split(separator: "=", maxSplits: 1)
                if kv.count == 2, let v = Double(kv[1]) { collected[String(kv[0]), default: []].append(v) }
            }
        }
        let load = loadavg()
        let keys = ["openFirstMInstr", "openMInstr", "settleMInstr", "updateMInstr", "afterMInstr", "idleMInstr", "openFirst", "open", "update", "openMainCPU", "updateMainCPU", "memoryFirst", "memory", "layers", "views", "released", "failed"]
        print("\(scene.name) (\(runs) runs x \(count) windows, median; load \(String(format: "%.1f", load[0])))")
        for k in keys {
            guard let v = collected[k] else { continue }
            let s = v.sorted()
            let spread = s.count > 1 && Measure.median(v) != 0 ? (s.last! - s.first!) / abs(Measure.median(v)) * 100 : 0
            print("  " + k.padding(toLength: 18, withPad: " ", startingAt: 0) + String(format: "%12.3f   (spread %.1f%%)", Measure.median(v), spread))
        }
    }

    static func loadavg() -> [Double] {
        var l = [Double](repeating: 0, count: 3)
        getloadavg(&l, 3)
        return l
    }

    static func subprocess(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = LoomBenchMain.subprocessPrefix + args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        try? p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static func openOne(_ scene: EngineScene) -> (NSWindow, BenchSide) {
        boot()
        let w = window(scene.size, index: 0)
        Measure.pump(0.3)
        let s = scene.open(frame: w.contentView!.bounds)
        guard show(s, in: w), Measure.spin(until: { s.ready }, timeout: 30) else { print("loom-bench: \(scene.name) not ready"); exit(1) }
        Measure.pump(0.5)
        return (w, s)
    }

    static func loop(_ scene: EngineScene, count: Int) {
        let (_, s) = openOne(scene)
        var samples: [Double] = []
        var walls: [Double] = []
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
        }
        let sorted = samples.sorted(), wall = walls.sorted()
        print(String(format: "loop %@: median %.3f M instr, p10 %.3f, p90 %.3f; wall median %.3f ms, p90 %.3f; n %d", scene.name, sorted[sorted.count / 2], sorted[sorted.count / 10], sorted[sorted.count * 9 / 10], wall[wall.count / 2], wall[wall.count * 9 / 10], count))
    }

    static func scroll(_ scene: EngineScene, steps: Int, step: CGFloat) {
        let (w, s) = openOne(scene)
        let driver = ScrollDriver(root: s.view)
        guard driver.found else { print("loom-bench: \(scene.name) has no scrollable list"); exit(1) }
        let offset0 = driver.offset
        let settle = ProcessInfo.processInfo.environment["LOOMBENCH_SETTLE"] == "1"
        let churn = ProcessInfo.processInfo.environment["LOOMBENCH_LAYER_CHURN"] == "1"
        var tree = Set<ObjectIdentifier>()
        if churn, let root = s.view.layer { Measure.layerSet(root, into: &tree) }
        var attached = 0, detached = 0, changedSteps = 0
        let frames = ProcessInfo.processInfo.environment["LOOMBENCH_FRAMES"] == "1"
        if frames { LoomView.beginFrameBatching() }
        let f0 = Measure.footprintKB()
        let idleRenders0 = s.view.metrics.idleRenders, idlePasses0 = s.view.metrics.idlePasses
        let k0 = Measure.commits(), p0 = Measure.process()
        let c0 = Measure.counters(), m0 = Measure.mainCPU(), t0 = CACurrentMediaTime()
        var phaseCommits = [UInt32](repeating: 0, count: 3)
        let split = ProcessInfo.processInfo.environment["LOOMBENCH_PATHS"] == "1"
        var windowSteps = 0, windowCost = 0.0, otherCost = 0.0
        for _ in 0 ..< steps {
            let ka = Measure.commits()
            let ia = split ? Measure.counters().instructions : 0
            autoreleasepool { driver.scroll(by: step * scene.direction) }
            let kb = Measure.commits()
            if split {
                let cost = Measure.counters().instructions - ia
                if s.view.scrollAppliedWithinListWindow { windowSteps += 1; windowCost += cost } else { otherCost += cost }
            }
            w.displayIfNeeded()
            if settle { s.view.waitForBackgroundWork() }
            let kc = Measure.commits()
            Measure.finishPass()
            phaseCommits[0] &+= kb &- ka
            phaseCommits[1] &+= kc &- kb
            phaseCommits[2] &+= Measure.commits() &- kc
            if churn, let root = s.view.layer {
                var next = Set<ObjectIdentifier>()
                Measure.layerSet(root, into: &next)
                let added = next.subtracting(tree).count, removed = tree.subtracting(next).count
                attached += added
                detached += removed
                if added + removed > 0 { changedSteps += 1 }
                tree = next
            }
        }
        if frames {
            LoomView.endFrameBatching()
            Measure.finishPass()
        }
        let c1 = Measure.counters()
        let k1 = Measure.commits(), p1 = Measure.process()
        let f1 = Measure.footprintKB()
        let repeats = Int(ProcessInfo.processInfo.environment["LOOMBENCH_SCROLL_REPEAT"] ?? "") ?? 0
        for r in 0 ..< repeats * 2 * steps {
            let back = (r / steps) % 2 == 0
            driver.scroll(by: (back ? -step : step) * scene.direction)
            w.displayIfNeeded()
            if settle { s.view.waitForBackgroundWork() }
            Measure.finishPass()
        }
        if repeats > 0 { return }
        let screens = abs(Double(driver.offset - offset0)) / Double(scene.size.height)
        let instr = c1.instructions - c0.instructions
        print(String(format: "scroll %@: %d steps of %.0f pt, %.2f screens; %.3f M instr total, %.3f M instr/screen, %.4f M instr/step; main CPU %.1f ms, wall %.1f ms", scene.name, steps, step, screens, instr, screens > 0 ? instr / screens : 0, instr / Double(steps), Measure.mainCPU() - m0, (CACurrentMediaTime() - t0) * 1000))
        print("perf scrollMInstrPerScreen=\(screens > 0 ? instr / screens : 0)")
        print("perf scrollMInstrPerStep=\(instr / Double(steps))")
        print("perf scrollProcessMInstrPerScreen=\(screens > 0 ? (p1.instructions - p0.instructions) / screens : 0)")
        print("perf scrollCACommitsPerStep=\(Double(k1 &- k0) / Double(steps)) inScrollCall=\(Double(phaseCommits[0]) / Double(steps)) inDisplay=\(Double(phaseCommits[1]) / Double(steps)) inRunLoopPass=\(Double(phaseCommits[2]) / Double(steps))")
        print("perf scrollFootprintKB=\(f1) scrollFootprintDeltaKB=\(f1 - f0) endLayers=\(Measure.layers(s.view.layer)) endLiveLayers=\(s.view.metrics.liveLayers) endCreatedLayers=\(s.view.metrics.createdLayers) endElements=\(s.view.metrics.elements)")
        if split {
            print("perf scrollWindowSteps=\(windowSteps) scrollWindowStepMInstr=\(windowSteps > 0 ? windowCost / Double(windowSteps) : 0) scrollOtherStepMInstr=\(steps > windowSteps ? otherCost / Double(steps - windowSteps) : 0)")
        }
        print("perf scrollIdleRendersPerStep=\(Double(s.view.metrics.idleRenders - idleRenders0) / Double(steps)) scrollIdlePassesPerStep=\(Double(s.view.metrics.idlePasses - idlePasses0) / Double(steps))")
        if churn {
            print("perf scrollLayersAttachedPerStep=\(Double(attached) / Double(steps)) scrollLayersDetachedPerStep=\(Double(detached) / Double(steps)) scrollTreeChangedSteps=\(changedSteps)")
        }
        if ProcessInfo.processInfo.environment["LOOMBENCH_SCROLL_HOLD"] != nil { Measure.hold() }
        let idle = ProcessInfo.processInfo.environment["LOOMBENCH_IDLE"].flatMap(Double.init) ?? 0
        if idle > 0 {
            Measure.pump(0.5)
            let i0 = Measure.process(), ik0 = Measure.commits()
            Measure.pump(idle)
            let i1 = Measure.process(), ik1 = Measure.commits()
            print("perf idleWakeupsPerSecond=\((i1.wakeups - i0.wakeups) / idle) idleCACommits=\(ik1 &- ik0) idleProcessMInstr=\(i1.instructions - i0.instructions) idleFrameClockRunning=\(s.view.frameClockRunning ? 1 : 0) settledFootprintKB=\(Measure.footprintKB())")
        }
    }

    static func resize(_ scene: EngineScene, steps: Int) {
        let (w, s) = openOne(scene)
        let width = w.frame.width
        let environment = ProcessInfo.processInfo.environment
        let live = environment["LOOMBENCH_RESIZE_LIVE"] != "0"
        let step = environment["LOOMBENCH_RESIZE_STEP"].flatMap(Double.init).map { CGFloat($0) } ?? 2
        if live { s.view.viewWillStartLiveResize() }
        let measures0 = s.view.layoutEngine.measureCount, shapes0 = s.view.textSystem.layouts
        let c0 = Measure.counters(), m0 = Measure.mainCPU(), t0 = CACurrentMediaTime()
        for i in 0 ..< steps * 2 {
            let d = CGFloat(i < steps ? i + 1 : steps * 2 - i - 1) * step
            w.setContentSize(NSSize(width: width - d, height: w.frame.height))
            w.displayIfNeeded()
            Measure.finishPass()
        }
        let cs = Measure.counters(), ms = Measure.mainCPU()
        let measures = Double(s.view.layoutEngine.measureCount - measures0) / Double(steps * 2), shapes = Double(s.view.textSystem.layouts - shapes0) / Double(steps * 2)
        if live { s.view.viewDidEndLiveResize() }
        Measure.finishPass()
        let c1 = Measure.counters()
        let instr = c1.instructions - c0.instructions
        let stepInstr = cs.instructions - c0.instructions
        print(String(format: "resize %@ (%@, %.0f pt/step): %d steps; %.3f M instr total, %.4f M instr/step; main CPU %.1f ms, %.3f ms/step; settle %.3f M instr, %.1f ms; wall %.1f ms", scene.name, live ? "live" : "not live", step, steps * 2, instr, stepInstr / Double(steps * 2), Measure.mainCPU() - m0, (ms - m0) / Double(steps * 2), c1.instructions - cs.instructions, Measure.mainCPU() - ms, (CACurrentMediaTime() - t0) * 1000))
        print(String(format: "  per step: %.1f element measures, %.1f text layouts", measures, shapes))
        print("perf resizeMInstrPerStep=\(stepInstr / Double(steps * 2)) resizeMainMsPerStep=\((ms - m0) / Double(steps * 2)) resizeSettleMInstr=\(c1.instructions - cs.instructions) resizeMeasuresPerStep=\(measures) resizeTextLayoutsPerStep=\(shapes)")
    }
}

final class ScrollDriver {
    private weak var loomView: LoomView?
    private weak var element: Element?

    init(root: LoomView) {
        var best: Element?
        root.runtime.root.forEachDescendant { e in
            guard e.kind == .scroll, e.contentSize.height > e.frame.height + 1 else { return }
            if best == nil || e.contentSize.height > best!.contentSize.height { best = e }
        }
        if root.runtime.root.kind == .scroll, root.runtime.root.contentSize.height > (best?.contentSize.height ?? 0) { best = root.runtime.root }
        loomView = root
        element = best
    }

    var found: Bool { element != nil }
    var offset: CGFloat { element?.scrollOffset.y ?? 0 }

    func scroll(by dy: CGFloat) {
        guard dy != 0, let loomView, let element else { return }
        loomView.scroll(element, by: dy)
    }
}

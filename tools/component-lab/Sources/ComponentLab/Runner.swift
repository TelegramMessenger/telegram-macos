import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

struct LabOptions {
    var scene: String
    var variant: String
    var out: URL
    var themes: [Bool]
    var anim: Bool
    var realtime = false
    var perf: Int
}

enum Runner {
    enum CaptureError: Error {
        case missingAnimations(legacyDuration: Double, loomDuration: Double)
        case requiresWindowServerCapture
        case missingPresentationFrame
    }

    static func env(dark: Bool) -> LabEnv {
        let palette = dark ? nightAccentPalette : dayClassicPalette
        return LabEnv(palette: palette, dark: dark, images: LabImages(palette: palette))
    }

    static func run(_ o: LabOptions) -> Int32 {
        guard let scene = LabRegistry.scene(o.scene) else {
            print("unknown scene \(o.scene); scenes: \(LabRegistry.scenes.map { $0.name }.joined(separator: ", "))")
            return 1
        }
        let all = scene.variants()
        let picked = o.variant == "all" ? all : all.filter { $0.name == o.variant }
        guard !picked.isEmpty else {
            print("unknown variant \(o.variant); variants: \(all.map { $0.name }.joined(separator: ", "))")
            return 1
        }
        try? FileManager.default.createDirectory(at: o.out, withIntermediateDirectories: true)
        var summary: [String] = []
        var failed = false
        for v in picked {
            for dark in o.themes {
                let tag = "\(v.name)-\(dark ? "night" : "day")"
                if let note = v.reportNote { summary.append("\(tag) (\(note))") }
                let dir = o.out.appendingPathComponent(tag)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                do {
                    let line = try still(v, dark: dark, dir: dir)
                    summary.append("\(tag): \(line)")
                    if o.anim, v.animate != nil {
                        let lines = try o.realtime ? realtimeAnimation(v, dark: dark, dir: dir) : animation(v, dark: dark, dir: dir)
                        summary.append(contentsOf: lines.map { "\(tag) anim \($0)" })
                    }
                } catch {
                    summary.append("\(tag): error \(error)")
                    failed = true
                }
            }
            if o.perf > 0 {
                summary.append(contentsOf: perf(scene: o.scene, variant: v.name, count: o.perf))
            }
        }
        let text = summary.joined(separator: "\n") + "\n"
        print(text, terminator: "")
        try? text.write(to: o.out.appendingPathComponent(o.variant == "all" ? "diff.txt" : "diff-\(o.variant).txt"), atomically: true, encoding: .utf8)
        return failed ? 1 : 0
    }

    static func build(_ v: LabVariant, env: LabEnv) throws -> (LabSide, LabSide) {
        v.prepare?()
        let legacy = LabSide(origin: NSPoint(x: 40, y: 80), size: v.size, env: env, tgWindow: v.tgWindow)
        let loom = LabSide(origin: NSPoint(x: 60 + v.size.width, y: 80), size: v.size, env: env, tgWindow: v.loomTGWindow)
        let view = v.legacy?(env) ?? NSView(frame: NSRect(origin: .zero, size: v.size))
        legacy.install(view)
        let doc = try LabLoom.compile(LabLoom.source(v))
        legacy.hideParticles = v.hideParticles
        loom.hideParticles = v.hideParticles
        legacy.offscreenCapture = v.loomTGWindow && ProcessInfo.processInfo.environment["LAB_OFFSCREEN"] == "1"
        loom.offscreenCapture = legacy.offscreenCapture
        let lv = LabLoom.make(doc, env: env, size: v.size, state: v.state, images: v.loomImages)
        v.loomSetup?(lv)
        loom.loomView = lv
        if let wrap = v.loomWrap?(lv, env) {
            lv.enclosingWrap = wrap
            loom.install(wrap)
        } else {
            loom.install(lv)
        }
        lv.updateNow()
        pump(0.15)
        for input in v.inputs {
            LabInputDriver.apply(input, v, legacy: view, loom: lv)
            pump(0.05)
        }
        pump(0.5)
        return (legacy, loom)
    }

    static func still(_ v: LabVariant, dark: Bool, dir: URL) throws -> String {
        let e = env(dark: dark)
        let (legacy, loom) = try build(v, env: e)
        defer { legacy.close(); loom.close() }
        if let key = v.phaseKey, let ll = legacy.canvas.layer, let lr = loom.canvas.layer {
            let t = v.phaseAt * (v.animDuration ?? 1)
            let bl = LabAnimations.begin(ll, key: key), br = LabAnimations.begin(lr, key: key)
            _ = LabAnimations.pause(ll)
            _ = LabAnimations.pause(lr)
            if let bl, let br {
                ll.timeOffset = bl + t
                lr.timeOffset = br + t
            }
            CATransaction.flush()
            pump(0.08)
        }
        if v.legacy == nil {
            guard let b = loom.capture() else { return "capture failed (screen recording permission?)" }
            LabImage.write(b, dir.appendingPathComponent("loom.png"))
            try? "loom only\n".write(to: dir.appendingPathComponent("diff.txt"), atomically: true, encoding: .utf8)
            return "loom only"
        }
        guard let a = legacy.capture(), let b = loom.capture() else { return "capture failed (screen recording permission?)" }
        LabImage.write(a, dir.appendingPathComponent("legacy.png"))
        LabImage.write(b, dir.appendingPathComponent("loom.png"))
        let d = LabImage.diff(a, b, out: dir.appendingPathComponent("diff.png"))
        try? (d.line + "\n").write(to: dir.appendingPathComponent("diff.txt"), atomically: true, encoding: .utf8)
        if let ll = legacy.canvas.layer, let lr = loom.canvas.layer {
            let el = LabAnimations.describeEmitters(ll), er = LabAnimations.describeEmitters(lr)
            if !el.isEmpty || !er.isEmpty {
                let text = (el.map { "legacy \($0)" } + er.map { "loom   \($0)" }).joined(separator: "\n")
                print(text)
                try? (text + "\n").write(to: dir.appendingPathComponent("emitters.txt"), atomically: true, encoding: .utf8)
            }
        }
        return d.line
    }

    static func animation(_ v: LabVariant, dark: Bool, dir: URL) throws -> [String] {
        let e = env(dark: dark)
        let (legacy, loom) = try build(v, env: e)
        defer { legacy.close(); loom.close() }
        if v.requiresAnimation, legacy.offscreenCapture { throw CaptureError.requiresWindowServerCapture }
        guard let input = v.animate, let ll = legacy.canvas.layer, let lr = loom.canvas.layer, let root = legacy.root, let lv = loom.loomView else { return ["no animation input"] }
        let bl = v.phaseKey.flatMap { LabAnimations.begin(ll, key: $0) }, br = v.phaseKey.flatMap { LabAnimations.begin(lr, key: $0) }
        var t0l = LabAnimations.pause(ll)
        var t0r = LabAnimations.pause(lr)
        if let bl, let br {
            t0l = bl
            t0r = br
        }
        if case .update = input {
            v.perfLegacyUpdate?(root)
            for (k, value) in v.perfLoomUpdate ?? [:] { lv.runtime.set(k, value) }
            lv.updateNow()
        }
        LabInputDriver.apply(input, v, legacy: root, loom: lv)
        let frozen = LabAppKitAnimations.freeze(root)
        autoreleasepool { CATransaction.flush() }
        pump(0.05)
        let al = LabAnimations.collect(ll, t0: t0l) + LabAppKitAnimations.describe(frozen)
        let ar = LabAnimations.collect(lr, t0: t0r)
        let dl = al.map { $0.begin + $0.duration }.max() ?? 0
        let dr = ar.map { $0.begin + $0.duration }.max() ?? 0
        let loomOnly = v.legacy == nil
        guard !v.requiresAnimation || ((loomOnly || dl > 0) && dr > 0) else {
            throw CaptureError.missingAnimations(legacyDuration: dl, loomDuration: dr)
        }
        var lines: [String] = []
        lines.append(String(format: "duration legacy %.3f s, loom %.3f s", dl, dr))
        lines.append(contentsOf: al.map { "  legacy \($0)" })
        lines.append(contentsOf: ar.map { "  loom   \($0)" })
        let total = max(v.animDuration ?? (loomOnly ? dr : v.legacyAdvance != nil ? max(dl, dr) : dl), 0.001)
        for f in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let t = v.legacyAdvance?(root, f * total) ?? f * total
            ll.timeOffset = t0l + t
            lr.timeOffset = t0r + t
            LabAppKitAnimations.apply(frozen, time: t)
            CATransaction.flush()
            pump(0.08)
            let pct = Int(f * 100)
            if loomOnly {
                guard let b = loom.capture() else {
                    if v.requiresAnimation { throw CaptureError.missingPresentationFrame }
                    continue
                }
                LabImage.write(b, dir.appendingPathComponent("loom-\(pct).png"))
                lines.append("  \(pct)%: loom only")
                continue
            }
            guard let a = legacy.capture(), let b = loom.capture() else {
                if v.requiresAnimation { throw CaptureError.missingPresentationFrame }
                continue
            }
            LabImage.write(a, dir.appendingPathComponent("legacy-\(pct).png"))
            LabImage.write(b, dir.appendingPathComponent("loom-\(pct).png"))
            let d = LabImage.diff(a, b, out: dir.appendingPathComponent("diff-\(pct).png"))
            lines.append("  \(pct)%: \(d.line)")
        }
        ll.speed = 1
        lr.speed = 1
        try? (lines.joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent("anim.txt"), atomically: true, encoding: .utf8)
        return lines
    }

    static func realtimeAnimation(_ v: LabVariant, dark: Bool, dir: URL) throws -> [String] {
        let e = env(dark: dark)
        let (legacy, loom) = try build(v, env: e)
        defer { legacy.close(); loom.close() }
        if v.requiresAnimation, legacy.offscreenCapture { throw CaptureError.requiresWindowServerCapture }
        guard let input = v.animate, let root = legacy.root, let lv = loom.loomView else { return ["no animation input"] }
        let total = max(v.animDuration ?? 0.25, 0.001)
        LabInputDriver.apply(input, v, legacy: root, loom: lv)
        let start = CACurrentMediaTime()
        var frames: [(Int, Double, CGImage, CGImage)] = []
        var skew: Double = 0
        for f in [0.0, 0.25, 0.5, 0.75, 1.0] {
            while CACurrentMediaTime() - start < f * total { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.001)) }
            let at = CACurrentMediaTime() - start
            guard let a = legacy.capture(), let b = loom.capture() else {
                if v.requiresAnimation { throw CaptureError.missingPresentationFrame }
                continue
            }
            skew = max(skew, CACurrentMediaTime() - start - at)
            frames.append((Int(f * 100), at, a, b))
        }
        pump(0.3)
        if let a = legacy.capture(), let b = loom.capture() { frames.append((101, CACurrentMediaTime() - start, a, b)) }
        var lines = [String(format: "realtime, duration %.3f s, both captures within %.3f s", total, skew)]
        for (pct, at, a, b) in frames {
            let tag = pct > 100 ? "settled" : "\(pct)"
            LabImage.write(a, dir.appendingPathComponent("rt-legacy-\(tag).png"))
            LabImage.write(b, dir.appendingPathComponent("rt-loom-\(tag).png"))
            let d = LabImage.diff(a, b, out: dir.appendingPathComponent("rt-diff-\(tag).png"))
            lines.append(String(format: "  %@ (at %.3f s): %@", pct > 100 ? "settled" : "\(pct)%", at, d.line))
        }
        let report = v.reportNote.map { [$0] + lines } ?? lines
        try? (report.joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent("realtime.txt"), atomically: true, encoding: .utf8)
        return lines
    }

    static func perf(scene: String, variant: String, count: Int) -> [String] {
        var lines: [String] = []
        var results: [String: [String: Double]] = [:]
        let hasLegacy = LabRegistry.scene(scene)?.variants().first(where: { $0.name == variant })?.legacy != nil
        for side in hasLegacy ? ["legacy", "loom"] : ["loom"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            p.arguments = ["--perf-side", side, scene, variant, String(count)]
            let pipe = Pipe()
            p.standardOutput = pipe
            try? p.run()
            p.waitUntilExit()
            let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            var r: [String: Double] = [:]
            for line in out.split(separator: "\n") where line.hasPrefix("perf ") {
                let kv = line.dropFirst(5).split(separator: "=")
                if kv.count == 2, let d = Double(kv[1]) { r[String(kv[0])] = d }
            }
            results[side] = r
        }
        let l = results["legacy"] ?? [:], m = results["loom"] ?? [:]
        lines.append("\(variant) perf x\(count): legacy vs loom")
        for (key, unit) in [("create", "ms"), ("createMInstr", "M"), ("update", "ms"), ("loopMedian", "ms"), ("loopMean", "ms"), ("updateMainCPU", "ms"), ("updateCPU", "ms"), ("afterMainCPU", "ms/0.5s"), ("afterCPU", "ms/0.5s"), ("updateMInstr", "M"), ("updateMCycles", "M"), ("afterMInstr", "M"), ("afterMCycles", "M"), ("memory", "KB"), ("loadedMs", "ms"), ("loadMainMInstr", "M"), ("loadProcMInstr", "M"), ("loadProcCPU", "ms"), ("filledLayers", ""), ("memoryLoaded", "KB"), ("idleCPU", "ms/2s"), ("idleMInstr", "M/2s"), ("idleProcMInstr", "M/2s"), ("idleLateCPU", "ms/2s"), ("idleLateMInstr", "M/2s"), ("layers", ""), ("views", "")] {
            let a = l[key] ?? -1, b = m[key] ?? -1
            let ratio = a > 0 ? String(format: " (%.2fx)", b / a) : ""
            lines.append(String(format: "  %@: %.2f vs %.2f %@%@", key, a, b, unit, ratio))
        }
        if let released = m["released"] { lines.append("  loom view released: \(released == 1 ? "yes" : "NO")") }
        return lines
    }
}

enum PerfSide {
    static func footprintKB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1024 : 0
    }

    static func mallocKB() -> Double {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return Double(stats.size_in_use) / 1024
    }

    static func cpuMS() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1000 + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1000
    }

    static func counts() -> (Double, Double) {
        guard let read = selfCounts else { return (0, 0) }
        var counts: (UInt64, UInt64) = (0, 0)
        let r = withUnsafeMutableBytes(of: &counts) { read(1, $0.baseAddress!, 16) }
        return r == 0 ? (Double(counts.0) / 1e6, Double(counts.1) / 1e6) : (0, 0)
    }

    private static let selfCounts: (@convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32)? = dlsym(dlopen(nil, RTLD_NOW), "thread_selfcounts").map { unsafeBitCast($0, to: (@convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32).self) }

    static func mainCPUMS() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000 }

    static func processCounts() -> (Double, Double) {
        var info = rusage_info_v4()
        let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
        return r == 0 ? (Double(info.ri_instructions) / 1e6, Double(info.ri_cycles) / 1e6) : (0, 0)
    }

    static func filledLayers(_ l: CALayer) -> Int { (l.contents != nil ? 1 : 0) + (l.sublayers ?? []).reduce(0) { $0 + filledLayers($1) } }

    static func countLayers(_ l: CALayer) -> Int { 1 + (l.sublayers ?? []).reduce(0) { $0 + countLayers($1) } }
    static func countViews(_ v: NSView) -> Int { 1 + v.subviews.reduce(0) { $0 + countViews($1) } }

    static func run(side: String, scene: String, variant: String, count: Int) {
        guard let v = LabRegistry.scene(scene)?.variants().first(where: { $0.name == variant }), side != "legacy" || v.legacy != nil else { return }
        let env = Runner.env(dark: false)
        let columns = max(1, Int(800 / max(1, v.size.width)))
        let rows = (count + columns - 1) / columns
        let size = NSSize(width: CGFloat(columns) * v.size.width, height: CGFloat(rows) * v.size.height)
        let host = LabSide(origin: NSPoint(x: 40, y: 40), size: NSSize(width: min(size.width, 1200), height: min(size.height, 900)), env: env)
        v.prepare?()
        let doc = try? LabLoom.compile(LabLoom.source(LabVariant(name: v.name, size: v.size, legacy: v.legacy, loom: "Wrap(spacing: 0) { for i in range(\(count)) { VStack(spacing: 0) { \(v.loom) }.frame(width: \(Int(v.size.width)), height: \(Int(v.size.height))) } }", decls: v.decls)))
        let bytes: Data = doc.map { Data($0.encoded()) } ?? Data()
        pump(0.3)
        let mem0 = footprintKB()
        var legacyViews: [NSView] = []
        weak var weakLoom: LoomView?
        let createProc0 = processCounts(), createCPU0 = cpuMS()
        let start = CACurrentMediaTime(), createCounts0 = counts()
        if side == "legacy", let makeLegacy = v.legacy {
            let container = LabCanvas(frame: NSRect(origin: .zero, size: size))
            for i in 0..<count {
                let view = makeLegacy(env)
                view.setFrameOrigin(NSPoint(x: CGFloat(i % columns) * v.size.width, y: CGFloat(i / columns) * v.size.height))
                container.addSubview(view)
                legacyViews.append(view)
            }
            host.install(container)
            host.window.displayIfNeeded()
        } else {
            guard let d = try? Document(data: bytes) else { print("perf decode failed"); return }
            autoreleasepool {
                let lv = LabLoom.make(d, env: env, size: size, state: v.state, images: v.loomImages)
                v.loomSetup?(lv)
                host.loomView = lv
                host.install(lv)
                lv.updateNow()
                host.window.displayIfNeeded()
                weakLoom = lv
            }
        }
        autoreleasepool { CATransaction.flush() }
        let create = (CACurrentMediaTime() - start) * 1000, createMInstr = counts().0 - createCounts0.0
        let loadStart = CACurrentMediaTime(), loadCounts0 = counts()
        let loadRoot: CALayer? = side == "legacy" ? host.window.contentView?.layer : host.loomView?.layer
        let filledTarget = v.loomImages != nil ? (loadRoot.map(filledLayers) ?? 0) + count : 0
        var probeInstr: Double = 0, probeCPU: Double = 0
        var lastFilled = v.loomImages == nil ? 0 : loadRoot.map(filledLayers) ?? 0, loadedAt = CACurrentMediaTime(), memory: Double = 0, quietSince = loadedAt, cpuMark = cpuMS()
        if v.loomImages == nil {
            pump(0.5)
            memory = footprintKB() - mem0
        }
        while v.loomImages != nil, CACurrentMediaTime() - loadStart < 10 {
            pump(0.01)
            let now = CACurrentMediaTime()
            if memory == 0, now - loadStart >= 0.5 { memory = footprintKB() - mem0 }
            let p0 = counts(), pc0 = mainCPUMS()
            let n = loadRoot.map(filledLayers) ?? 0
            let p1 = counts()
            probeInstr += p1.0 - p0.0
            probeCPU += mainCPUMS() - pc0
            if n != lastFilled { lastFilled = n; loadedAt = now }
            if now - quietSince >= 0.1 {
                let c = cpuMS() - probeCPU
                if c - cpuMark >= 4 || now - loadedAt < 0.3 || lastFilled < filledTarget { quietSince = now; cpuMark = c } else if memory != 0 { break }
            }
        }
        if memory == 0 { memory = footprintKB() - mem0 }
        let loadCounts1 = counts(), loadProc1 = processCounts(), loadCPU1 = cpuMS()
        let memoryLoaded = footprintKB() - mem0
        var loomOriginals: [String: Value] = [:]
        if let u = v.perfLoomUpdate, let lv = host.loomView {
            for k in u.keys { loomOriginals[k] = lv.runtime.value(of: k) }
        }
        let updateStart = CACurrentMediaTime()
        let updateCPU0 = mainCPUMS(), updateAll0 = cpuMS(), counts0 = counts()
        if side == "legacy" {
            if let u = v.perfLegacyUpdate { legacyViews.forEach(u) }
            host.window.displayIfNeeded()
        } else if let u = v.perfLoomUpdate {
            autoreleasepool {
                guard let lv = host.loomView else { return }
                for (k, value) in u { lv.runtime.set(k, value) }
                lv.updateNow()
            }
        } else if let a = v.perfLoomAction {
            autoreleasepool {
                guard let lv = host.loomView else { return }
                a(lv)
            }
        }
        autoreleasepool { CATransaction.flush() }
        let update = (CACurrentMediaTime() - updateStart) * 1000
        let updateCPU = mainCPUMS() - updateCPU0, updateAll = cpuMS() - updateAll0, counts1 = counts()
        let settle0 = mainCPUMS(), settleAll0 = cpuMS()
        pump(0.5)
        let settleCPU = mainCPUMS() - settle0, settleAll = cpuMS() - settleAll0, counts2 = counts()
        if let loops = ProcessInfo.processInfo.environment["LAB_PROFILE_LOOP"].flatMap(Int.init), loops > 0 {
            var times: [Double] = []
            let gap = ProcessInfo.processInfo.environment["LAB_PROFILE_GAP"].flatMap(Double.init) ?? 0
            if side == "legacy" {
                if let u = v.perfLegacyUpdate, let back = v.perfLegacyRevert {
                    for i in 0..<loops {
                        let t = CACurrentMediaTime()
                        legacyViews.forEach(i % 2 == 0 ? back : u)
                        host.window.displayIfNeeded()
                        autoreleasepool { CATransaction.flush() }
                        times.append((CACurrentMediaTime() - t) * 1000)
                        if gap > 0 { pump(gap) }
                    }
                }
            } else if let u = v.perfLoomUpdate, let lv = host.loomView {
                let original = loomOriginals
                for i in 0..<loops {
                    autoreleasepool {
                        let t = CACurrentMediaTime()
                        for (k, value) in u { lv.runtime.set(k, i % 2 == 0 ? (original[k] ?? value) : value) }
                        lv.updateNow()
                        CATransaction.flush()
                        times.append((CACurrentMediaTime() - t) * 1000)
                    }
                    if gap > 0 { pump(gap) }
                }
            }
            if !times.isEmpty {
                times.sort()
                print("perf loopMedian=\(times[times.count / 2])")
                print("perf loopMean=\(times.reduce(0, +) / Double(times.count))")
            }
        }
        let cpu0 = cpuMS(), idleCounts0 = counts(), idleProcess0 = processCounts()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let idle = cpuMS() - cpu0, idleCounts1 = counts(), idleProcess1 = processCounts()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let idleLate = cpuMS() - cpu0 - idle, idleCounts2 = counts()
        print("perf create=\(create)")
        print("perf createMInstr=\(createMInstr)")
        print("perf update=\(update)")
        print("perf updateMainCPU=\(updateCPU)")
        print("perf updateCPU=\(updateAll)")
        print("perf afterMainCPU=\(settleCPU)")
        print("perf afterCPU=\(settleAll)")
        print("perf updateMInstr=\(counts1.0 - counts0.0)")
        print("perf updateMCycles=\(counts1.1 - counts0.1)")
        print("perf afterMInstr=\(counts2.0 - counts1.0)")
        print("perf afterMCycles=\(counts2.1 - counts1.1)")
        print("perf memory=\(memory)")
        print("perf loadedMs=\((loadedAt - start) * 1000)")
        print("perf loadMainMInstr=\(createMInstr + loadCounts1.0 - loadCounts0.0 - probeInstr)")
        print("perf loadProcMInstr=\(loadProc1.0 - createProc0.0 - probeInstr)")
        print("perf loadProcCPU=\(loadCPU1 - createCPU0 - probeCPU)")
        print("perf filledLayers=\(Double(lastFilled))")
        print("perf memoryLoaded=\(memoryLoaded)")
        print("perf idleCPU=\(idle)")
        print("perf idleMInstr=\(idleCounts1.0 - idleCounts0.0)")
        print("perf idleProcMInstr=\(idleProcess1.0 - idleProcess0.0)")
        print("perf idleLateCPU=\(idleLate)")
        print("perf idleLateMInstr=\(idleCounts2.0 - idleCounts1.0)")
        print("perf layers=\(Double(host.canvas.layer.map(countLayers) ?? 0))")
        print("perf views=\(Double(countViews(host.canvas)))")
        if side == "loom" {
            autoreleasepool { host.close() }
            pump(0.3)
            print("perf released=\(weakLoom == nil ? 1 : 0)")
        }
    }
}

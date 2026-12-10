import AppKit
import QuartzCore
import LoomCore
import LoomUI
import LoomBenchKit

enum ListBenchWheel {
    private final class FrameCounter: NSObject {
        var frames = 0
        @objc func step(_ link: AnyObject) { frames += 1 }
    }

    private static func spin(_ seconds: Double) {
        let until = CACurrentMediaTime() + seconds
        while CACurrentMediaTime() < until {}
    }

    private struct Pacing {
        var frames = 0
        var presented = 0
        var collided = 0
        var dropped = 0
        var histogram = [0, 0, 0, 0]
        var mean = 0.0
        var deviation = 0.0
        var p50 = 0.0
        var p99 = 0.0
        var rate = 0.0
        var halvedShare = 0.0
        var work = 0.0
        var delayP50 = 0.0
        var delayP90 = 0.0
        var levels: [Int: (count: Int, sum: Double, squares: Double, dropped: Int)] = [:]
    }

    private static func pacing(_ samples: [LoomFrameSample], from: Double, to: Double) -> Pacing {
        let list = samples.filter { $0.timestamp >= from && $0.timestamp < to }
        var p = Pacing()
        guard list.count > 2 else { return p }
        p.frames = list.count
        var intervals: [Double] = []
        var last = -Double.infinity
        var lastDivisor = 1
        var works: [Double] = []
        var delays: [Double] = []
        for s in list {
            delays.append(max(0, s.start - s.timestamp) * 1000)
            let vsync = 1 / s.nativeRate
            let late = max(0, s.end - s.target)
            let shown = s.target + (late > 0 ? (late / vsync).rounded(.up) * vsync : 0)
            works.append((s.end - s.start) * 1000)
            if s.divisor > 1 { p.halvedShare += 1 }
            guard shown > last + vsync * 0.5 else {
                p.collided += 1
                continue
            }
            if last.isFinite {
                let d = shown - last
                intervals.append(d * 1000)
                let units = Int((d / vsync).rounded())
                p.histogram[min(3, max(0, units - 1))] += 1
                let expected = max(lastDivisor, s.divisor)
                let drops = max(0, units - expected)
                p.dropped += drops
                if lastDivisor == s.divisor {
                    var level = p.levels[s.divisor] ?? (0, 0, 0, 0)
                    level.count += 1
                    level.sum += d * 1000
                    level.squares += d * d * 1_000_000
                    level.dropped += drops
                    p.levels[s.divisor] = level
                }
            }
            last = shown
            lastDivisor = s.divisor
            p.presented += 1
        }
        p.halvedShare /= Double(list.count)
        guard !intervals.isEmpty else { return p }
        p.mean = intervals.reduce(0, +) / Double(intervals.count)
        p.deviation = (intervals.reduce(0) { $0 + ($1 - p.mean) * ($1 - p.mean) } / Double(intervals.count)).squareRoot()
        let sorted = intervals.sorted()
        p.p50 = sorted[sorted.count / 2]
        p.p99 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.99))]
        p.rate = p.mean > 0 ? 1000 / p.mean : 0
        p.work = works.sorted()[works.count / 2]
        delays.sort()
        p.delayP50 = delays[delays.count / 2]
        p.delayP90 = delays[min(delays.count - 1, delays.count * 9 / 10)]
        return p
    }

    private static func firstDrop(_ samples: [LoomFrameSample], from: Double) -> (time: Double, divisor: Int)? {
        var last = -Double.infinity
        var lastDivisor = 1
        for s in samples where s.timestamp >= from {
            let vsync = 1 / s.nativeRate
            let late = max(0, s.end - s.target)
            let shown = s.target + (late > 0 ? (late / vsync).rounded(.up) * vsync : 0)
            guard shown > last + vsync * 0.5 else { continue }
            if last.isFinite, Int(((shown - last) / vsync).rounded()) > max(lastDivisor, s.divisor) {
                return (s.timestamp - from, max(lastDivisor, s.divisor))
            }
            last = shown
            lastDivisor = s.divisor
        }
        return nil
    }

    private static func emit(_ prefix: String, _ p: Pacing) {
        ListBench.emit("\(prefix)Frames", Double(p.frames))
        ListBench.emit("\(prefix)PresentedPerSecond", p.rate)
        ListBench.emit("\(prefix)IntervalMeanMs", p.mean)
        ListBench.emit("\(prefix)IntervalStdMs", p.deviation)
        ListBench.emit("\(prefix)IntervalP50Ms", p.p50)
        ListBench.emit("\(prefix)IntervalP99Ms", p.p99)
        ListBench.emit("\(prefix)Dropped", Double(p.dropped))
        ListBench.emit("\(prefix)Collided", Double(p.collided))
        ListBench.emit("\(prefix)HalvedShare", p.halvedShare)
        ListBench.emit("\(prefix)WorkP50Ms", p.work)
        ListBench.emit("\(prefix)StartDelayP50Ms", p.delayP50)
        ListBench.emit("\(prefix)StartDelayP90Ms", p.delayP90)
        print("lb \(prefix)Histogram=1v:\(p.histogram[0]) 2v:\(p.histogram[1]) 3v:\(p.histogram[2]) 4v+:\(p.histogram[3])")
        for (divisor, level) in p.levels.sorted(by: { $0.key < $1.key }) where level.count > 1 {
            let mean = level.sum / Double(level.count)
            let deviation = max(0, level.squares / Double(level.count) - mean * mean).squareRoot()
            print("lb \(prefix)Level\(120 / divisor)Hz=frames:\(level.count) meanMs:\(String(format: "%.2f", mean)) stdMs:\(String(format: "%.2f", deviation)) dropped:\(level.dropped)")
        }
    }

    static func run(driver: ListBenchDriver, window: NSWindow, set: ListBenchSet) {
        let environment = ProcessInfo.processInfo.environment
        let rate = environment["LB_WHEEL_HZ"].flatMap(Double.init) ?? 120
        let velocity = environment["LB_WHEEL_VELOCITY"].flatMap(Double.init) ?? 1500
        let seconds = environment["LB_WHEEL_SECONDS"].flatMap(Double.init) ?? 3
        let loadMs = environment["LB_WHEEL_LOAD_MS"].flatMap(Double.init) ?? 0
        let loadSeconds = environment["LB_WHEEL_LOAD_SECONDS"].flatMap(Double.init) ?? seconds
        let ramp = environment["LB_WHEEL_LOAD_RAMP"].flatMap(Double.init) ?? 0
        let phaseless = environment["LB_WHEEL_PHASELESS"] == "1"
        let momentum = !phaseless && environment["LB_WHEEL_MOMENTUM"] == "1"
        let traced = environment["LB_WHEEL_PACING"] == "1" || loadMs > 0
        guard let (view, _) = driver.loom else {
            print("lb wheelScroll needs a Loom list (driver=\(driver.kind))")
            ListBench.emit("failed", 1)
            return
        }
        LoomView.framesIgnoreOcclusion = true
        let screen = NSScreen.main ?? NSScreen.screens[0]
        window.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.minY + 40))
        window.orderFrontRegardless()
        Measure.pump(0.6)
        print("lb screenHz=\(screen.loomMaximumFramesPerSecondValue)")
        ListBench.emit("wheelEventHz", rate)
        ListBench.emit("wheelVelocity", velocity)
        ListBench.emit("wheelPhaseless", phaseless ? 1 : 0)
        let point = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
        let direction = environment["LB_WHEEL_DIRECTION"].flatMap(Double.init) ?? Double(set.wheelDirection ?? set.direction)
        let sign: Double = direction > 0 ? -1 : 1
        var remainder = 0.0
        func send(_ kind: LabWheel.Kind, _ distance: Double) {
            remainder += distance
            let whole = remainder.rounded(.towardZero)
            remainder -= whole
            guard let e = LabWheel.event(kind, dy: Int32(whole * sign)) else { return }
            view.scrollWheel(with: e, at: point)
        }
        var samples: [LoomFrameSample] = []
        if traced {
            samples.reserveCapacity(Int(seconds * 130) + 256)
            LoomView.frameClockProbe = { samples.append($0) }
        }
        let counter = FrameCounter()
        var link: AnyObject?
        if #available(macOS 14.0, *) {
            let l = view.displayLink(target: counter, selector: #selector(FrameCounter.step(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }
        let offset0 = driver.offset
        let commits0 = CACommitCounter.read()
        let instructions0 = Measure.counters().instructions
        let cpu0 = Measure.mainCPU()
        let start = CACurrentMediaTime()
        var events = 0
        var stopLoad: (() -> Void)?
        if loadMs > 0 {
            stopLoad = view.loomFrames(maxFps: 0) { _ in
                let share = ramp > 0 ? min(1, (CACurrentMediaTime() - start) / ramp) : 1
                spin(loadMs * share / 1000)
            }
        }
        var loadEnded = loadMs > 0 ? 0.0 : start
        var transitions: [(time: Double, divisor: Int)] = []
        var divisor = view.frameClockDivisor
        if momentum {
            send(.began, 0)
            send(.ended, 0)
            send(.momentumBegan, 0)
        } else if !phaseless {
            send(.began, 0)
        }
        var sent = start
        var peak = Measure.footprintKB()
        let timer = Timer(timeInterval: 1 / rate, repeats: true) { _ in
            let now = CACurrentMediaTime()
            send(phaseless ? .phaseless : momentum ? .momentumChanged : .changed, velocity * (now - sent))
            sent = now
            events += 1
            if events % 12 == 0 { peak = max(peak, Measure.footprintKB()) }
            if let stop = stopLoad, now - start >= loadSeconds {
                stop()
                stopLoad = nil
                loadEnded = now
            }
            if view.frameClockDivisor != divisor {
                divisor = view.frameClockDivisor
                transitions.append((now, divisor))
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        while CACurrentMediaTime() - start < seconds {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        timer.invalidate()
        stopLoad?()
        if stopLoad != nil { loadEnded = CACurrentMediaTime() }
        stopLoad = nil
        if momentum { send(.momentumEnded, 0) } else if !phaseless { send(.ended, 0) }
        let end = CACurrentMediaTime()
        Measure.pump(0.15)
        LoomView.frameClockProbe = nil
        let elapsed = CACurrentMediaTime() - start
        let instructions = Measure.counters().instructions - instructions0
        let cpu = Measure.mainCPU() - cpu0
        let commits = CACommitCounter.commits(since: commits0).map(Double.init)
        if #available(macOS 14.0, *), let l = link as? CADisplayLink { l.invalidate() }
        let frames = max(1, Double(counter.frames))
        ListBench.emit("wheelEvents", Double(events))
        ListBench.emit("wheelEventsPerSecond", Double(events) / elapsed)
        ListBench.emit("wheelDisplayFramesPerSecond", frames / elapsed)
        if let commits {
            ListBench.emit("wheelCACommitsPerSecond", commits / elapsed)
            ListBench.emit("wheelCACommitsPerFrame", commits / frames)
        }
        ListBench.emit("wheelMainMInstrPerFrame", instructions / frames)
        ListBench.emit("wheelMainMInstrPerEvent", instructions / max(1, Double(events)))
        ListBench.emit("wheelMainCPUPerSecondMs", cpu / elapsed)
        let scrolled = abs(Double(driver.offset - offset0))
        let expectedPoints = velocity * (end - start)
        ListBench.emit("wheelScrolledPoints", scrolled)
        ListBench.emit("wheelExpectedPoints", expectedPoints)
        ListBench.emit("wheelPointsPerSecond", scrolled / (end - start))
        ListBench.emit("wheelPeakFootprintMB", peak / 1024)
        if traced {
            ListBench.emit("paceTransitions", Double(view.frameClockPacingTransitions))
            let firstHalved = transitions.first { $0.divisor > 1 }
            let recovered = transitions.first { $0.divisor == 1 && $0.time >= loadEnded }
            print("lb paceSteps=" + transitions.map { String(format: "%.3f:%d", $0.time - start, 120 / $0.divisor) }.joined(separator: ","))
            ListBench.emit("paceSettleSeconds", firstHalved.map { $0.time - start } ?? -1)
            ListBench.emit("paceRecoverSeconds", loadMs > 0 ? recovered.map { $0.time - loadEnded } ?? -1 : -1)
            let drop = firstDrop(samples, from: start)
            ListBench.emit("paceFirstDropSeconds", drop?.time ?? -1)
            ListBench.emit("paceFirstDropDivisor", Double(drop?.divisor ?? -1))
            let settle = environment["LB_WHEEL_SETTLE"].flatMap(Double.init) ?? 0.5
            let loadEnd = loadMs > 0 ? loadEnded : end
            emit("paceLoad", pacing(samples, from: start + settle, to: loadEnd))
            emit("paceSettling", pacing(samples, from: start, to: min(loadEnd, start + settle)))
            if loadMs > 0, end - loadEnded > 2.6 {
                emit("paceFree", pacing(samples, from: loadEnded + 2.5, to: end))
            }
        }
        Measure.pump(0.7)
        ListBench.emit("wheelIdleLinkRunning", view.frameClockRunning ? 1 : 0)
        ListBench.emit("wheelSettledFootprintMB", Measure.footprintKB() / 1024)
        if scrolled < expectedPoints * 0.5 {
            print("lb wheelScroll moved \(scrolled) of \(expectedPoints) points: the list sits at the edge it scrolls toward (LB_WHEEL_DIRECTION) or the wheel events were not delivered")
            ListBench.emit("failed", 1)
            fflush(stdout)
            exit(1)
        }
    }
}

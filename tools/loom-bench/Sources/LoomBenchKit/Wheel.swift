import AppKit
import QuartzCore
import LoomCore
import LoomUI

enum Wheel {
    private final class FrameCounter: NSObject {
        var frames = 0
        var root: CALayer?
        var tree = Set<ObjectIdentifier>()
        var attached = 0, detached = 0, changedFrames = 0
        @objc func step(_ link: AnyObject) {
            frames += 1
            guard let root else { return }
            var next = Set<ObjectIdentifier>()
            Measure.layerSet(root, into: &next)
            let added = next.subtracting(tree).count, removed = tree.subtracting(next).count
            attached += added
            detached += removed
            if added + removed > 0 { changedFrames += 1 }
            tree = next
        }
    }

    private final class PresentationSampler {
        private let lock = NSLock()
        private var samples: [(t: Double, y: Double)] = []
        private var running = true
        private let layer: CALayer

        init(_ layer: CALayer) {
            self.layer = layer
            let thread = Thread { [weak self] in
                while let self, self.isRunning {
                    CATransaction.begin()
                    let t = CACurrentMediaTime()
                    let y = Double(self.layer.presentation()?.position.y ?? self.layer.position.y)
                    CATransaction.commit()
                    self.lock.lock()
                    self.samples.append((t, y))
                    self.lock.unlock()
                    usleep(500)
                }
            }
            thread.qualityOfService = .userInteractive
            thread.start()
        }

        private var isRunning: Bool {
            lock.lock()
            defer { lock.unlock() }
            return running
        }

        func stop() -> [(t: Double, y: Double)] {
            lock.lock()
            running = false
            let out = samples
            lock.unlock()
            return out
        }
    }

    private static func event(phase: Int64, momentum: Int64, dy: Int32, at time: Double? = nil) -> NSEvent? {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0) else { return nil }
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        guard let time else { return NSEvent(cgEvent: cg) }
        cg.timestamp = CGEventTimestamp(time * 1e9)
        if let e = NSEvent(cgEvent: cg), abs(e.timestamp - time) < 0.001 { return e }
        var info = mach_timebase_info()
        mach_timebase_info(&info)
        cg.timestamp = CGEventTimestamp(time * 1e9 * Double(info.denom) / Double(info.numer))
        return NSEvent(cgEvent: cg)
    }

    private static func scrollElement(_ view: LoomView) -> Element? {
        var best: Element?
        view.runtime.root.forEachDescendant { e in
            guard e.kind == .scroll, e.contentSize.height > e.frame.height + 1 else { return }
            if best == nil || e.contentSize.height > best!.contentSize.height { best = e }
        }
        if view.runtime.root.kind == .scroll, view.runtime.root.contentSize.height > (best?.contentSize.height ?? 0) { best = view.runtime.root }
        return best
    }

    static func run(_ scene: EngineScene) {
        let environment = ProcessInfo.processInfo.environment
        let rate = environment["LOOMBENCH_WHEEL_HZ"].flatMap(Double.init) ?? 120
        let velocity = environment["LOOMBENCH_WHEEL_VELOCITY"].flatMap(Double.init) ?? 2400
        let seconds = environment["LOOMBENCH_WHEEL_SECONDS"].flatMap(Double.init) ?? 3
        let fling = environment["LOOMBENCH_WHEEL_FLING"] == "1"
        let stallMs = environment["LOOMBENCH_WHEEL_STALL_MS"].flatMap(Double.init) ?? 0
        let stallAt = environment["LOOMBENCH_WHEEL_STALL_AT"].flatMap(Double.init) ?? 0.25
        let touchAt = environment["LOOMBENCH_WHEEL_TOUCH_AT"].flatMap(Double.init)
        if let lookahead = environment["LOOMBENCH_WHEEL_LOOKAHEAD"].flatMap(Double.init) { LoomLayerScrolling.glideLookahead = CGFloat(lookahead) }
        Perf.boot()
        LoomView.framesIgnoreOcclusion = true
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let w = Perf.window(scene.size, index: 0)
        w.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.minY + 40))
        Measure.pump(0.3)
        let s = scene.open(frame: w.contentView!.bounds)
        guard Perf.show(s, in: w), Measure.spin(until: { s.ready }, timeout: 30) else { print("loom-bench: \(scene.name) not ready"); exit(1) }
        Measure.pump(0.8)
        let view = s.view
        let driver = ScrollDriver(root: view)
        guard driver.found else { print("loom-bench: \(scene.name) has no scrollable list"); exit(1) }
        let point = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
        let sign: Double = scene.direction > 0 ? -1 : 1
        var remainder = 0.0
        var sent = 0.0
        func send(_ phase: Int64, _ momentum: Int64, _ distance: Double, at time: Double? = nil) {
            remainder += distance
            let whole = remainder.rounded(.towardZero)
            remainder -= whole
            sent += whole
            guard let e = event(phase: phase, momentum: momentum, dy: Int32(whole * sign), at: time) else { return }
            autoreleasepool { view.scrollWheel(with: e, at: point) }
        }
        let content = scrollElement(view).flatMap { view.scrollContentLayers(of: $0).first }
        let sampler = fling && environment["LOOMBENCH_WHEEL_SAMPLE"] != "0" ? content.map(PresentationSampler.init) : nil
        let counter = FrameCounter()
        if environment["LOOMBENCH_LAYER_CHURN"] == "1", let root = view.layer {
            counter.root = root
            Measure.layerSet(root, into: &counter.tree)
        }
        var link: AnyObject?
        if #available(macOS 14.0, *) {
            let l = view.displayLink(target: counter, selector: #selector(FrameCounter.step(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }
        let offset0 = driver.offset
        let f0 = Measure.footprintKB()
        var peak = f0
        let k0 = Measure.commits(), p0 = Measure.process(), c0 = Measure.counters(), m0 = Measure.mainCPU()
        let start = CACurrentMediaTime()
        var events = 0
        let decay = -log(environment["LOOMBENCH_WHEEL_DECAY"].flatMap(Double.init) ?? 0.998) * 1000
        func travelled(_ t: Double) -> Double { velocity / decay * (1 - exp(-decay * max(0, t))) }
        var slot = 0
        var stalled = stallMs <= 0
        var momentumDone = false
        var touchedAt: Double?
        var touchJump = 0.0
        if fling {
            send(1, 0, 0)
            send(4, 0, 0)
            slot = 1
            send(0, 1, travelled(1 / rate), at: start + 1 / rate)
        } else {
            send(1, 0, 0)
        }
        let timer = Timer(timeInterval: 1 / rate, repeats: true) { _ in
            if fling {
                guard !momentumDone else { return }
                let now = CACurrentMediaTime()
                if let touchAt, touchedAt == nil, now - start >= touchAt, let content {
                    CATransaction.flush()
                    let before = Double(content.presentation()?.position.y ?? content.position.y)
                    let t0 = CACurrentMediaTime()
                    let v = sign * (travelled(t0 - start + 0.001) - travelled(t0 - start)) * 1000
                    send(128, 0, 0)
                    CATransaction.flush()
                    usleep(20000)
                    let t1 = CACurrentMediaTime()
                    let after = Double(content.presentation()?.position.y ?? content.position.y)
                    let reach = before + v * (t1 - t0)
                    let lo = min(before, reach) - 0.5, hi = max(before, reach) + 0.5
                    touchJump = after < lo ? lo - after : after > hi ? after - hi : 0
                    touchedAt = now - start
                    momentumDone = true
                    return
                }
                while Double(slot + 1) / rate <= now - start {
                    slot += 1
                    let t = Double(slot) / rate
                    let speedLeft = velocity * exp(-decay * t)
                    if speedLeft < 10 {
                        send(0, 3, 0, at: start + t)
                        momentumDone = true
                        break
                    }
                    send(0, 2, travelled(t) - travelled(t - 1 / rate), at: start + t)
                }
                if !stalled, now - start >= stallAt {
                    stalled = true
                    usleep(useconds_t(stallMs * 1000))
                }
            } else {
                send(2, 0, velocity / rate)
            }
            events += 1
            if events % 12 == 0 { peak = max(peak, Measure.footprintKB()) }
        }
        RunLoop.main.add(timer, forMode: .common)
        while CACurrentMediaTime() - start < seconds {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        timer.invalidate()
        if fling { if !momentumDone { send(0, 3, 0) } } else { send(4, 0, 0) }
        Measure.pump(fling ? 2.5 : 0.7)
        let elapsed = CACurrentMediaTime() - start
        let c1 = Measure.counters(), p1 = Measure.process(), k1 = Measure.commits(), m1 = Measure.mainCPU()
        let f1 = Measure.footprintKB()
        if #available(macOS 14.0, *), let l = link as? CADisplayLink { l.invalidate() }
        let frames = max(1, Double(counter.frames))
        let screens = abs(Double(driver.offset - offset0)) / Double(scene.size.height)
        print("perf wheelScreenHz=\(screen.loomMaximumFramesPerSecondValue) wheelEvents=\(events) wheelDisplayFrames=\(Int(frames)) wheelScreens=\(screens)")
        print("perf wheelCACommitsPerFrame=\(Double(k1 &- k0) / frames) wheelCACommitsPerEvent=\(Double(k1 &- k0) / max(1, Double(events)))")
        print("perf wheelMainMInstrPerFrame=\((c1.instructions - c0.instructions) / frames) wheelMainMInstrPerScreen=\(screens > 0 ? (c1.instructions - c0.instructions) / screens : 0) wheelProcessMInstrPerScreen=\(screens > 0 ? (p1.instructions - p0.instructions) / screens : 0) wheelMainCPUms=\(m1 - m0)")
        if counter.root != nil {
            print("perf wheelTreeChangedFrames=\(counter.changedFrames) wheelLayersAttachedPerFrame=\(Double(counter.attached) / frames) wheelLayersDetachedPerFrame=\(Double(counter.detached) / frames)")
        }
        print("perf wheelFootprintKB=\(f1) wheelPeakFootprintKB=\(peak) wheelFootprintDeltaKB=\(f1 - f0) wheelElapsed=\(elapsed)")
        if let sampler {
            let samples = sampler.stop()
            let p0 = samples.first?.y ?? 0
            func presented(_ t: Double) -> Double? {
                var lo = 0, hi = samples.count
                while lo < hi {
                    let mid = (lo + hi) / 2
                    if samples[mid].t < t { lo = mid + 1 } else { hi = mid }
                }
                return lo < samples.count ? samples[lo].y : nil
            }
            let end = touchedAt ?? min(seconds, log(velocity / 10) / decay)
            var frozen = 0, frozenInStall = 0, moving = 0
            var k = 1
            while Double(k) / rate < end {
                let a = start + Double(k - 1) / rate, b = start + Double(k) / rate
                if abs(travelled(b - start) - travelled(a - start)) > 1, let ya = presented(a), let yb = presented(b) {
                    moving += 1
                    if abs(yb - ya) < 0.25 {
                        frozen += 1
                        if stallMs > 0, a - start >= stallAt, a - start < stallAt + stallMs / 1000 + 0.05 { frozenInStall += 1 }
                    }
                }
                k += 1
            }
            var best = (lag: 0.0, rms: Double.infinity, p95: 0.0)
            for lagMs in stride(from: 0.0, through: 60.0, by: 1.0) {
                var squares = 0.0, n = 0.0
                var errors: [Double] = []
                var j = Int(lagMs / 1000 * rate) + 2
                while Double(j) / rate < end - 0.05 {
                    let t = start + Double(j) / rate
                    if let y = presented(t) {
                        let ref = p0 + sign * travelled(t - start - lagMs / 1000)
                        let error = abs(y - ref)
                        squares += error * error
                        errors.append(error)
                        n += 1
                    }
                    j += 1
                }
                if n > 0, (squares / n).squareRoot() < best.rms {
                    errors.sort()
                    best = (lagMs, (squares / n).squareRoot(), errors[min(errors.count - 1, Int(Double(errors.count) * 0.95))])
                }
            }
            var reach = -Double.infinity
            var backwardFrames = 0, backwardMax = 0.0, firstBackward = -1.0
            var previous: Double?
            var j = 0
            while let last = samples.last, start + Double(j) / rate <= last.t {
                let t = start + Double(j) / rate
                if let y = presented(t) {
                    let progress = (y - p0) * sign
                    if let previous, progress < previous - 0.25 {
                        backwardFrames += 1
                        if firstBackward < 0 { firstBackward = t - start }
                    }
                    reach = max(reach, progress)
                    backwardMax = max(backwardMax, reach - progress)
                    previous = progress
                }
                j += 1
            }
            print("perf glideBackwardFrames=\(backwardFrames) glideBackwardMax=\(backwardMax) glideFirstBackwardS=\(firstBackward) glideMomentumEndS=\(log(velocity / 10) / decay)")
            let finalDistance = abs(Double(driver.offset - offset0))
            let ys = samples.map(\.y)
            print("perf glideSamples=\(samples.count) glidePresentedRange=\((ys.max() ?? 0) - (ys.min() ?? 0))")
            print("perf glideMovingFrames=\(moving) glideFrozenFrames=\(frozen) glideFrozenInStall=\(frozenInStall) glideLagMs=\(best.lag) glideErrorRms=\(best.rms) glideErrorP95=\(best.p95) glideDistance=\(finalDistance) appKitDistance=\(abs(sent)) glideDistanceError=\(finalDistance - abs(sent)) glideTouchJump=\(touchJump) glideIssues=\(view.glideIssues) glideShifted=\(view.glideShifted)")
        }
        Measure.pump(0.5)
        let i0 = Measure.process(), ik0 = Measure.commits()
        Measure.pump(2)
        let i1 = Measure.process(), ik1 = Measure.commits()
        print("perf idleWakeupsPerSecond=\((i1.wakeups - i0.wakeups) / 2) idleCACommits=\(ik1 &- ik0) idleProcessMInstr=\(i1.instructions - i0.instructions) idleFrameClockRunning=\(view.frameClockRunning ? 1 : 0) settledFootprintKB=\(Measure.footprintKB())")
    }
}

private extension NSScreen {
    var loomMaximumFramesPerSecondValue: Int {
        if #available(macOS 12.0, *) { return maximumFramesPerSecond }
        return 60
    }
}

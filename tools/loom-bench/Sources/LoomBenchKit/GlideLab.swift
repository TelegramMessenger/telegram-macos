import AppKit
import QuartzCore
import LoomCompiler
import LoomCore
import LoomUI

enum GlideLab {
    struct Input {
        let t: Double
        let phase: Int64
        let momentum: Int64
        let dy: Double
        var line = false
    }

    struct Scenario {
        let name: String
        let start: CGFloat
        let inputs: [Input]
        let duration: Double
        var release: Double? = nil
    }

    enum Target: String, CaseIterable {
        case appKit = "appkit"
        case loom = "loom"
    }

    struct Run {
        var frames: [(t: Double, y: Double)] = []
        var commits = 0.0
        var origin = 0.0
    }

    static let viewport = NSSize(width: 420, height: 640)
    static let rows = 1000
    static let rowHeight: CGFloat = 40
    static var maxY: CGFloat = CGFloat(rows) * rowHeight - viewport.height
    static var middle: CGFloat = 6000
    static let scene = ProcessInfo.processInfo.environment["GLIDE_SCENE"].flatMap { EngineScenes.named($0) }
    static let eventRate = 120.0
    static let systemDecayPerMs = 0.99673

    private static func gesture(from t0: Double, velocity: (Double) -> Double, length: Double, rest: Double = 0, touch: Bool = true) -> (inputs: [Input], end: Double, release: Double) {
        var inputs: [Input] = []
        let dt = 1 / eventRate
        if touch { inputs.append(Input(t: t0, phase: 128, momentum: 0, dy: 0)) }
        var t = t0 + dt
        var first = true
        var last = 0.0
        var carry = 0.0
        while t <= t0 + length + 1e-9 {
            let v = velocity(t - t0)
            let exact = -v * dt + carry
            let whole = exact.rounded(.towardZero)
            carry = exact - whole
            inputs.append(Input(t: t, phase: first ? 1 : 2, momentum: 0, dy: whole))
            first = false
            last = v
            t += dt
        }
        let end = t - dt + rest + dt
        inputs.append(Input(t: end, phase: 4, momentum: 0, dy: 0))
        return (inputs, end, rest > 0.05 ? 0 : last)
    }

    private static func momentum(from t0: Double, velocity v0: Double, until stop: Double = .infinity) -> [Input] {
        guard abs(v0) > 50 else { return [] }
        let k = -log(systemDecayPerMs) * 1000
        let dt = 1 / eventRate
        var inputs: [Input] = []
        var t = t0 + dt
        var travelled = 0.0
        var sent = 0.0
        var first = true
        while t < stop {
            let s = t - t0
            let x = v0 / k * (1 - exp(-k * s))
            let speed = abs(v0) * exp(-k * s)
            if speed < 10 {
                inputs.append(Input(t: t, phase: 0, momentum: 3, dy: 0))
                return inputs
            }
            let whole = (x - sent).rounded(.towardZero)
            sent += whole
            inputs.append(Input(t: t, phase: 0, momentum: first ? 1 : 2, dy: -whole))
            travelled = x
            first = false
            t += dt
        }
        inputs.append(Input(t: stop, phase: 0, momentum: 3, dy: 0))
        return inputs
    }

    private static func flick(_ speed: Double, at t0: Double = 0.05, ramp: Double = 0.06, stopAt stop: Double = .infinity) -> [Input] {
        let g = gesture(from: t0, velocity: { s in speed * min(1, 0.4 + 0.6 * s / ramp) }, length: ramp + 0.03)
        return g.inputs + momentum(from: g.end, velocity: g.release, until: stop)
    }

    private static func sized(_ name: String, peak: Double, length: Double, lift: Double) -> Scenario {
        let shape: (Double) -> Double = { s in
            let u = min(1, s / length)
            let rise = sin(Double.pi * min(1, u / 0.6) / 2)
            let fall = u <= 0.6 ? 1 : 1 - (1 - lift) * (u - 0.6) / 0.4
            return peak * max(0.15, rise) * fall
        }
        let g = gesture(from: 0.05, velocity: shape, length: length)
        return Scenario(name: name, start: middle, inputs: g.inputs + momentum(from: g.end, velocity: g.release), duration: 2.6, release: g.end)
    }

    static func scenarios() -> [Scenario] {
        var list: [Scenario] = []
        list.append(sized("tiny", peak: 350, length: 0.05, lift: 0.7))
        list.append(sized("small", peak: 700, length: 0.06, lift: 0.7))
        list.append(sized("small-fast", peak: 1200, length: 0.05, lift: 0.9))
        list.append(sized("medium", peak: 2000, length: 0.08, lift: 0.8))
        list.append(sized("large", peak: 4500, length: 0.09, lift: 0.9))
        list.append(sized("huge", peak: 9000, length: 0.09, lift: 1))
        list.append(Scenario(name: "flick-3000", start: middle, inputs: flick(3000), duration: 3.4))
        list.append(Scenario(name: "flick-8000", start: middle, inputs: flick(8000, ramp: 0.05), duration: 3.6))
        let slow = gesture(from: 0.05, velocity: { _ in 600 }, length: 0.4)
        list.append(Scenario(name: "slow-release", start: middle, inputs: slow.inputs + momentum(from: slow.end, velocity: slow.release), duration: 2.8))
        let rested = gesture(from: 0.05, velocity: { _ in 1500 }, length: 0.2, rest: 0.12)
        list.append(Scenario(name: "rest-then-lift", start: middle, inputs: rested.inputs, duration: 1.2))
        let touchAt = 0.5
        var interrupt = flick(3000, stopAt: touchAt)
        interrupt.append(Input(t: touchAt + 0.001, phase: 128, momentum: 0, dy: 0))
        interrupt.append(Input(t: touchAt + 0.2, phase: 8, momentum: 0, dy: 0))
        list.append(Scenario(name: "touch-interrupt", start: middle, inputs: interrupt, duration: 1.4))
        let reverseAt = 0.45
        var reverse = flick(3000, stopAt: reverseAt)
        reverse += flick(-3000, at: reverseAt)
        list.append(Scenario(name: "reverse-mid-glide", start: middle, inputs: reverse, duration: 3.6))
        list.append(Scenario(name: "top-impact", start: 500, inputs: flick(-3000), duration: 2.2))
        list.append(Scenario(name: "bottom-impact", start: maxY - 500, inputs: flick(3000), duration: 2.2))
        let pull = gesture(from: 0.05, velocity: { _ in -400 }, length: 0.45, rest: 0.1)
        list.append(Scenario(name: "pull-top", start: 0, inputs: pull.inputs, duration: 1.8))
        var lines: [Input] = []
        for i in 0..<8 { lines.append(Input(t: 0.05 + Double(i) * 0.04, phase: 0, momentum: 0, dy: -1, line: true)) }
        list.append(Scenario(name: "wheel-lines", start: middle, inputs: lines, duration: 1.2))
        let recorded: [Double] = [-19.412, -96.722, -246.917]
        var fixture: [Input] = [Input(t: 0.05, phase: 128, momentum: 0, dy: 0)]
        var previous = 0.0
        for (i, tr) in recorded.enumerated() {
            fixture.append(Input(t: 0.05 + Double(i + 1) / 60, phase: i == 0 ? 1 : 2, momentum: 0, dy: tr - previous))
            previous = tr
        }
        let fixtureEnd = 0.05 + 4.0 / 60
        fixture.append(Input(t: fixtureEnd, phase: 4, momentum: 0, dy: 0))
        fixture += momentum(from: fixtureEnd, velocity: 3119)
        list.append(Scenario(name: "ios-medium-flick", start: 0, inputs: fixture, duration: 3.4))
        return list
    }

    private static func cgEvent(_ input: Input, at time: Double) -> NSEvent? {
        let units: CGScrollEventUnit = input.line ? .line : .pixel
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 1, wheel1: Int32(input.dy.rounded()), wheel2: 0, wheel3: 0) else { return nil }
        if !input.line {
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: input.phase)
            cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: input.momentum)
        }
        cg.timestamp = CGEventTimestamp(time * 1e9)
        if let e = NSEvent(cgEvent: cg), abs(e.timestamp - time) < 0.001 { return e }
        var info = mach_timebase_info()
        mach_timebase_info(&info)
        cg.timestamp = CGEventTimestamp(time * 1e9 * Double(info.denom) / Double(info.numer))
        return NSEvent(cgEvent: cg)
    }

    private final class Link: NSObject {
        var targets: [Double] = []
        var sample: (() -> Double)?
        var values: [Double] = []
        @objc func step(_ link: AnyObject) {
            guard #available(macOS 14.0, *), let link = link as? CADisplayLink else { return }
            targets.append(link.targetTimestamp)
            if let sample { values.append(sample()) }
        }
    }

    private final class Sampler {
        private let lock = NSLock()
        private var samples: [(t: Double, y: Double)] = []
        private var running = true
        private(set) var transactions = 0
        init(_ layer: CALayer) {
            let thread = Thread { [weak self] in
                while let self, self.isRunning {
                    CATransaction.begin()
                    let t = CACurrentMediaTime()
                    let y = Double(layer.presentation()?.position.y ?? layer.position.y)
                    CATransaction.commit()
                    self.lock.lock()
                    self.samples.append((t, y))
                    self.transactions += 1
                    self.lock.unlock()
                    usleep(300)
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
            usleep(2000)
            let out = samples
            lock.unlock()
            return out
        }
    }

    private static func value(_ samples: [(t: Double, y: Double)], at t: Double) -> Double? {
        var lo = 0, hi = samples.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if samples[mid].t < t { lo = mid + 1 } else { hi = mid }
        }
        if lo >= samples.count { return samples.last?.y }
        if lo == 0 { return samples[0].y }
        let a = samples[lo - 1], b = samples[lo]
        let f = b.t > a.t ? (t - a.t) / (b.t - a.t) : 1
        return a.y + (b.y - a.y) * f
    }

    private static func deliver(_ scenario: Scenario, to view: NSView, at point: NSPoint, sink: (NSEvent) -> Void) -> Double {
        let start = CACurrentMediaTime() + 0.05
        var next = 0
        while CACurrentMediaTime() < start + scenario.duration {
            let now = CACurrentMediaTime()
            while next < scenario.inputs.count, start + scenario.inputs[next].t <= now {
                if let e = cgEvent(scenario.inputs[next], at: start + scenario.inputs[next].t) { autoreleasepool { sink(e) } }
                next += 1
            }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.0005))
        }
        return start
    }

    private static func appKitPath(_ scenario: Scenario) -> Run {
        var run = Run()
        var y = Double(scenario.start)
        var next = 0
        var t = 0.0
        let lineStep = 10.0
        while t < scenario.duration {
            while next < scenario.inputs.count, scenario.inputs[next].t <= t {
                let input = scenario.inputs[next]
                y -= input.line ? input.dy * lineStep : input.dy
                y = min(max(y, 0), Double(maxY))
                next += 1
            }
            run.frames.append((t, y))
            t += 1 / eventRate
        }
        return run
    }

    private static func runLoom(_ scenario: Scenario, target: Target, window: NSWindow) -> Run {
        let source = """
        ScrollView {
            List(spacing: 0) {
                for i in range(\(rows)) { Text("Row \\(i)").frame(height: \(Int(rowHeight))).fillWidth() }
            }
        }
        """
        let view: LoomView
        if let scene {
            window.setContentSize(scene.size)
            let side = scene.open(frame: NSRect(origin: .zero, size: scene.size))
            window.contentView = side.view
            _ = Measure.spin(until: { side.ready }, timeout: 30)
            view = side.view
        } else {
            guard let document = try? LoomCompiler.compile(source) else { return Run() }
            view = LoomView(document: document, frame: NSRect(origin: .zero, size: viewport))
            view.hostedViewsFollowScroll = true
            window.contentView = view
        }
        view.updateNow()
        Measure.pump(0.2)
        guard let scroll = largestScroll(view) else { return Run() }
        view.scroll(scroll, toOffset: scenario.start, animated: false)
        view.updateNow()
        Measure.pump(0.3)
        guard let content = view.scrollContentLayers(of: scroll).first else { return Run() }
        CATransaction.flush()
        let p0 = Double(content.presentation()?.position.y ?? content.position.y)
        let model0 = Double(scroll.scrollOffset.y)
        let sampler = Sampler(content)
        let link = Link()
        var displayLink: AnyObject?
        if #available(macOS 14.0, *) {
            let l = view.displayLink(target: link, selector: #selector(Link.step(_:)))
            l.add(to: .main, forMode: .common)
            displayLink = l
        }
        let k0 = Measure.commits()
        let s0 = sampler.transactions
        let point = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        let origin = deliver(scenario, to: view, at: point) { view.scrollWheel(with: $0, at: point) }
        let k1 = Measure.commits()
        let s1 = sampler.transactions
        if #available(macOS 14.0, *), let l = displayLink as? CADisplayLink { l.invalidate() }
        let samples = sampler.stop()
        var run = Run()
        run.origin = origin
        run.frames = link.targets.compactMap { t in value(samples, at: t).map { (t, model0 + (p0 - $0)) } }
        let own = Double(k1 &- k0) - Double(s1 - s0)
        run.commits = max(0, own) / Double(max(1, link.targets.count))
        return run
    }

    private static func largestScroll(_ view: LoomView) -> Element? {
        var best: Element?
        view.runtime.root.forEachDescendant { e in
            guard e.kind == .scroll, e.contentSize.height > e.frame.height + 1 else { return }
            if best == nil || e.contentSize.height > best!.contentSize.height { best = e }
        }
        return best ?? view.firstScroll()
    }

    private struct Metrics {
        var rms = 0.0
        var finalDiff = 0.0
        var final = 0.0
        var frozen = 0
        var reversals = 0
        var maxJerk = 0.0
        var p95Jerk = 0.0
        var peak = 0.0
        var settle = 0.0
        var coast = 0.0
        var coastTime = 0.0
        var commits = 0.0
    }

    private static func metrics(_ run: Run, start: Double, reference: Run?, release: Double?) -> Metrics {
        var m = Metrics()
        let frames = run.frames
        guard frames.count > 3, let t0 = frames.first?.t else { return m }
        if let release, let lifted = value(frames, at: run.origin + release) {
            m.coast = abs(frames.last!.y - lifted)
            let steps = zip(frames, frames.dropFirst())
            let lastMove = steps.filter { abs($1.y - $0.y) > 0.25 }.last?.1.t ?? run.origin + release
            m.coastTime = max(0, lastMove - run.origin - release)
        }
        m.final = frames.last!.y
        m.commits = run.commits
        let steps = zip(frames, frames.dropFirst()).map { $1.y - $0.y }
        let moving = steps.indices.filter { abs(steps[$0]) > 0.25 }
        if let first = moving.first, let last = moving.last {
            m.settle = frames[last + 1].t - frames[first].t
            var sign = 0.0
            for i in first...last {
                let d = steps[i]
                if abs(d) < 0.05 { m.frozen += 1; continue }
                if abs(d) > 0.25 {
                    let s = d > 0 ? 1.0 : -1.0
                    if sign != 0, s != sign { m.reversals += 1 }
                    sign = s
                }
            }
            var jerks: [Double] = []
            if last > first {
                for i in (first + 1)...last { jerks.append(abs(steps[i] - steps[i - 1])) }
            }
            jerks.sort()
            m.maxJerk = jerks.last ?? 0
            m.p95Jerk = jerks.isEmpty ? 0 : jerks[min(jerks.count - 1, Int(Double(jerks.count) * 0.95))]
        }
        m.peak = frames.map { max(-$0.y, $0.y - Double(maxY), 0) }.max() ?? 0
        if let reference, !reference.frames.isEmpty {
            let r0 = reference.frames[0].t
            var squares = 0.0
            var n = 0.0
            for f in frames {
                guard let y = value(reference.frames.map { ($0.t - r0, $0.y) }, at: f.t - t0) else { continue }
                squares += (f.y - y) * (f.y - y)
                n += 1
            }
            m.rms = n > 0 ? (squares / n).squareRoot() : 0
            m.finalDiff = m.final - reference.frames.last!.y
        }
        _ = start
        return m
    }

    public static func run(_ names: [String]) {
        Perf.boot()
        LoomView.framesIgnoreOcclusion = true
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.minY + 40), size: viewport), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        Measure.pump(0.3)
        if let scene {
            window.setContentSize(scene.size)
            let side = scene.open(frame: NSRect(origin: .zero, size: scene.size))
            window.contentView = side.view
            _ = Measure.spin(until: { side.ready }, timeout: 30)
            side.view.updateNow()
            Measure.pump(0.3)
            if let scroll = largestScroll(side.view) {
                maxY = scroll.maxScrollOffset
                middle = (maxY / 2).rounded()
            }
            print("scene \(scene.name) maxY=\(maxY)")
            window.contentView = NSView(frame: NSRect(origin: .zero, size: scene.size))
            Measure.pump(0.3)
        }
        let all = scenarios()
        let chosen = names.isEmpty || names == ["all"] ? all : all.filter { names.contains($0.name) }
        let targets = (ProcessInfo.processInfo.environment["GLIDE_TARGETS"]?.split(separator: ",").compactMap { Target(rawValue: String($0)) }) ?? Target.allCases
        print("scenario | target | rms vs AppKit momentum path pt | final pt | final diff pt | frozen frames | reversals | max jerk pt/f2 | p95 jerk | peak overscroll pt | moving s | commits/frame | coast pt | coast s")
        for scenario in chosen {
            var reference: Run?
            for target in targets {
                let run = target == .appKit ? appKitPath(scenario) : runLoom(scenario, target: target, window: window)
                if target == .appKit { reference = run }
                let m = metrics(run, start: Double(scenario.start), reference: target == .appKit ? nil : reference, release: scenario.release)
                print(String(format: "%@ | %@ | %.1f | %.1f | %.1f | %d | %d | %.2f | %.2f | %.1f | %.2f | %.2f | %.1f | %.2f", scenario.name, target.rawValue, m.rms, m.final, m.finalDiff, m.frozen, m.reversals, m.maxJerk, m.p95Jerk, m.peak, m.settle, m.commits, m.coast, m.coastTime))
                if ProcessInfo.processInfo.environment["GLIDE_DUMP"] == "1" {
                    print("curve \(scenario.name) \(target.rawValue) " + run.frames.map { String(format: "%.4f:%.1f", $0.t - (run.frames.first?.t ?? 0), $0.y) }.joined(separator: " "))
                }
                if target != .appKit {
                    window.contentView = NSView(frame: NSRect(origin: .zero, size: viewport))
                    Measure.pump(0.3)
                }
            }
        }
    }
}

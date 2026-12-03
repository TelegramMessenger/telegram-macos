import AppKit
import ColorPalette
import LoomCore
@testable import LoomUI
@testable import RevealOptions
import TGUIKit

struct SwipeOptionSpec {
    var id: String
    var title: String
    var icon: String?
    var color: String
    var destructive = false
    var fill = false
}

struct SwipeConfig {
    var leading: [SwipeOptionSpec]
    var trailing: [SwipeOptionSpec]
    var pills = false
    var surface = true
}

struct SwipeScript {
    var direction: CGFloat
    var drags: [CGFloat]
    var release = false
    var fraction: Double = 1
    var steps: Int? = nil
    var closeFraction: Double? = nil
}

enum SwipeLegacy {
    static func nsColor(_ hex: String, env: LabEnv) -> NSColor {
        if hex == "accent" { return env.palette.accent }
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return NSColor(v)
    }

    static func options(_ specs: [SwipeOptionSpec], env: LabEnv) -> [RevealOption] {
        specs.enumerated().map { i, s in
            let icon: RevealOptionIcon = s.icon.flatMap { env.images.image($0) }.map { .image($0) } ?? .none
            return RevealOption(key: Int32(i), title: s.title, icon: icon, color: nsColor(s.color, env: env), iconColor: .white, textColor: env.palette.grayText, isDestructive: s.destructive)
        }
    }

    static func configuration(_ c: SwipeConfig) -> RevealOptionsConfiguration {
        c.pills ? .news : .chatList
    }

    static func run(_ script: SwipeScript, config: SwipeConfig, motion: inout RevealMotion, size: NSSize) -> Int {
        motion.begin(highlightAlpha: 0)
        for t in script.drags {
            motion.change(translation: Double(t), velocity: 0, distanceFromCommitEdge: .greatestFiniteMagnitude)
        }
        if script.release, let last = script.drags.last {
            let commit = motion.end(translation: Double(last), velocity: 0, cancelled: false, animated: true)
            if commit {
                let specs = script.direction > 0 ? config.leading : config.trailing
                let primary = script.direction > 0 ? specs.first : specs.last
                if primary?.fill == true {
                    motion.settle(to: Double(size.width + 74), velocity: motion.body.velocity, animated: true, filling: true)
                } else {
                    motion.settle(to: 0, velocity: motion.body.velocity, animated: true)
                }
            }
        }
        var probe = motion
        var steps = 0
        while !probe.isAtRest && steps < 600 {
            probe.advance(by: 1 / 120)
            steps += 1
        }
        let k = script.steps.map { min($0, steps) } ?? Int((script.fraction * Double(steps)).rounded())
        for _ in 0..<k { motion.advance(by: 1 / 120) }
        guard let close = script.closeFraction else { return k }
        motion.settle(to: 0, velocity: motion.body.velocity, animated: true)
        var closing = motion
        var closeSteps = 0
        while !closing.isAtRest && closeSteps < 600 {
            closing.advance(by: 1 / 120)
            closeSteps += 1
        }
        let c = Int((close * Double(closeSteps)).rounded())
        for _ in 0..<c { motion.advance(by: 1 / 120) }
        return c
    }
}

final class SwipeLegacyHost: View {
    let config: SwipeConfig
    let script: SwipeScript
    let env: LabEnv
    let container = View()
    let optionsView: RevealOptionsView
    let surface = CALayer()
    var motion = RevealMotion()
    var ran = false

    init(size: NSSize, config: SwipeConfig, script: SwipeScript, env: LabEnv) {
        self.config = config
        self.script = script
        self.env = env
        let isLeft = script.direction > 0
        optionsView = RevealOptionsView(isLeft: isLeft, configuration: SwipeLegacy.configuration(config), animationFactory: nil)
        optionsView.setOptions(SwipeLegacy.options(isLeft ? config.leading : config.trailing, env: env))
        super.init(frame: NSRect(origin: .zero, size: size))
        backgroundColor = env.palette.background
        container.frame = bounds
        let avatar = View(frame: NSRect(x: 10, y: 9, width: 44, height: 44))
        avatar.backgroundColor = env.palette.accent
        let bar = View(frame: NSRect(x: 74, y: 25, width: 160, height: 12))
        bar.backgroundColor = env.palette.grayText
        container.addSubview(avatar)
        container.addSubview(bar)
        addSubview(container)
        if config.surface {
            surface.zPosition = -2
            if #available(macOS 10.15, *) { surface.cornerCurve = .continuous }
            surface.frame = container.bounds.insetBy(dx: 3, dy: 3)
            surface.cornerRadius = 14
            surface.backgroundColor = env.palette.grayHighlight.cgColor
        }
    }

    required init?(coder: NSCoder) { fatalError() }
    required init(frame frameRect: NSRect) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window = window, !ran else { return }
        ran = true
        let scale = window.backingScaleFactor
        motion.configure(optionsView.motionParameters(width: bounds.width, height: bounds.height, displayScale: scale))
        addSubview(optionsView)
                _ = SwipeLegacy.run(script, config: config, motion: &motion, size: bounds.size)
        render(scale: scale)
    }

    func render(scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let value = (CGFloat(motion.body.value) * scale).rounded() / scale
        container.setFrameOrigin(NSPoint(x: script.direction * value, y: 0))
        let distance = max(0, value)
        if script.direction > 0 {
            optionsView.frame = NSRect(x: 0, y: 0, width: distance, height: bounds.height)
        } else {
            optionsView.frame = NSRect(x: bounds.width - distance, y: 0, width: distance, height: bounds.height)
        }
        optionsView.render(motion: motion)
        let opacity = CGFloat(min(1, max(0, motion.surfaceOpacity.value)))
        if config.surface, opacity > 0, let l = container.layer {
            if surface.superlayer == nil { l.insertSublayer(surface, at: 0) }
            surface.opacity = Float(opacity)
        } else {
            surface.removeFromSuperlayer()
        }
        if motion.state == .closed { optionsView.removeFromSuperview() }
        CATransaction.commit()
    }
}

enum SwipeScene: LabScene {
    static let name = "swipe"
    static let summary = "packages/RevealOptions (RevealOptionsView + RevealMotion stepped at 1/120 s, as RevealOptionsController renders) vs Loom .reveal(leading:, trailing:) swipe actions: drags, rest states, settle/fill frames, circles and pills, destructive (K-007)"

    static let size = NSSize(width: 400, height: 62)

    static let chat = SwipeConfig(
        leading: [SwipeOptionSpec(id: "read", title: "Read", icon: "lab.check.white", color: "accent")],
        trailing: [
            SwipeOptionSpec(id: "mute", title: "Mute", icon: "lab.more.white", color: "#ff9500"),
            SwipeOptionSpec(id: "delete", title: "Delete", icon: "lab.close.white", color: "#ff3b30"),
            SwipeOptionSpec(id: "archive", title: "Archive", icon: "lab.plus.white", color: "#8e8e93", fill: true),
        ])
    static let destructive = SwipeConfig(
        leading: [],
        trailing: [
            SwipeOptionSpec(id: "archive", title: "Archive", icon: "lab.plus.white", color: "#8e8e93"),
            SwipeOptionSpec(id: "delete", title: "Delete", icon: "lab.close.white", color: "#ff3b30", destructive: true),
        ])
    static let pills = SwipeConfig(
        leading: [],
        trailing: [
            SwipeOptionSpec(id: "interesting", title: "Interesting", icon: nil, color: "accent"),
            SwipeOptionSpec(id: "not", title: "Not interested", icon: nil, color: "#ff3b30"),
        ], pills: true, surface: false)
    static let pillsIcons = SwipeConfig(
        leading: [],
        trailing: [
            SwipeOptionSpec(id: "interesting", title: "Interesting", icon: "lab.check.white", color: "accent"),
            SwipeOptionSpec(id: "not", title: "Not interested", icon: "lab.close.white", color: "#ff3b30"),
        ], pills: true, surface: false)

    static func loomOptions(_ specs: [SwipeOptionSpec]) -> String {
        "[" + specs.map { s in
            var parts = ["\"id\": \"\(s.id)\"", "\"title\": \"\(s.title)\"", "\"color\": \(s.color == "accent" ? ".accent" : "\"\(s.color)\"")", "\"iconColor\": .white", "\"textColor\": .secondary"]
            if let icon = s.icon { parts.append("\"icon\": \"\(icon)\"") }
            if s.destructive { parts.append("\"destructive\": true") }
            if s.fill { parts.append("\"fill\": true") }
            return "[" + parts.joined(separator: ", ") + "]"
        }.joined(separator: ", ") + "]"
    }

    static func loom(_ c: SwipeConfig) -> String {
        let style = c.pills ? ", style: \"pills\"" : ""
        let surface = c.surface ? ", surface: .highlight" : ""
        return """
        ScrollView {
            List(spacing: 0) {
                for item in items key item.id {
                    HStack(spacing: 20) {
                        Rect().fill(.accent).frame(width: 44, height: 44)
                        Rect().fill(.secondary).frame(width: 160, height: 12)
                    }.justify(.start).padding(leading: 10).frame(height: 62).fillWidth()
                        .reveal(leading: \(loomOptions(c.leading)), trailing: \(loomOptions(c.trailing))\(style)\(surface)) { emit("reveal", item.id, action) }
                }
            }
        }.frame(width: 400, height: 62).background(.card)
        """
    }

    static func revealAnimations(_ layer: CALayer) -> [CAAnimation] {
        var out: [CAAnimation] = []
        func visit(_ l: CALayer) {
            for key in l.animationKeys() ?? [] where key.hasPrefix("loom.reveal.") {
                if let a = l.animation(forKey: key) { out.append(a) }
            }
            l.sublayers?.forEach(visit)
        }
        visit(layer)
        return out
    }

    static func waitForKeyframes(_ s: LoomSwipeSession?) {
        let deadline = Date().addingTimeInterval(2)
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        } while Date() < deadline && s != nil && s?.rest == nil && s?.motion.isAtRest == false
    }

    static func driveLoom(_ view: NSView, config: SwipeConfig, script: SwipeScript, steps k: Int) {
        guard let lv = view as? LoomView, let layer = lv.layer else { return }
        guard lv.beginReveal(at: CGPoint(x: 200, y: 31), direction: script.direction) else {
            print("swipe: beginReveal failed")
            return
        }
        for t in script.drags {
            lv.revealSession?.time = CACurrentMediaTime()
            lv.updateReveal(translation: t * script.direction, velocity: 0)
        }
        lv.revealSession?.time = CACurrentMediaTime()
        if script.release, let last = script.drags.last { lv.endReveal(translation: last * script.direction, velocity: 0) }
        waitForKeyframes(lv.revealSession)
        if !script.release && script.steps == nil {
            let deadline = Date().addingTimeInterval(4)
            while Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                guard let s = lv.revealSession else { break }
                if let r = s.rest, r.motion.isAtRest, CACurrentMediaTime() > r.time + 0.05 { break }
                if s.rest == nil, s.motion.isAtRest { break }
            }
            return
        }
        let begin = revealAnimations(layer).map(\.beginTime).max() ?? layer.convertTime(CACurrentMediaTime(), from: nil)
        lv.revealSession?.generation += 1
        layer.speed = 0
        layer.timeOffset = begin + Double(k) / 120
    }

    static func legacySteps(_ config: SwipeConfig, _ script: SwipeScript, env: LabEnv) -> Int {
        let isLeft = script.direction > 0
        let view = RevealOptionsView(isLeft: isLeft, configuration: SwipeLegacy.configuration(config), animationFactory: nil)
        view.setOptions(SwipeLegacy.options(isLeft ? config.leading : config.trailing, env: env))
        var motion = RevealMotion()
        motion.configure(view.motionParameters(width: size.width, height: size.height, displayScale: 2))
                return SwipeLegacy.run(script, config: config, motion: &motion, size: size)
    }

    static func variant(_ name: String, _ config: SwipeConfig, _ script: SwipeScript) -> LabVariant {
        LabVariant(name: name, size: size, legacy: { env in
            SwipeLegacyHost(size: size, config: config, script: script, env: env)
        }, loom: loom(config), decls: "state items = []", state: ["items": .list([.record(["id": .int(1)])])],
        inputs: [.act(legacy: { _ in }, loom: { view in
            let env = Runner.env(dark: false)
            driveLoom(view, config: config, script: script, steps: legacySteps(config, script, env: env))
        })])
    }

    static func otherClose(_ fraction: Double) -> LabVariant {
        let config = SwipeConfig(leading: chat.leading, trailing: chat.trailing, surface: false)
        let first = SwipeScript(direction: -1, drags: [80, 160], release: true, closeFraction: fraction)
        let second = SwipeScript(direction: -1, drags: [0])
        let tall = NSSize(width: size.width, height: size.height * 2)
        return LabVariant(name: "other-close-\(Int(fraction * 100))", size: tall, legacy: { env in
            let canvas = LabCanvas(frame: NSRect(origin: .zero, size: tall))
            let a = SwipeLegacyHost(size: size, config: config, script: first, env: env)
            let b = SwipeLegacyHost(size: size, config: config, script: second, env: env)
            b.setFrameOrigin(NSPoint(x: 0, y: size.height))
            canvas.addSubview(a)
            canvas.addSubview(b)
            return canvas
        }, loom: loom(config).replacingOccurrences(of: ".frame(width: 400, height: 62)", with: ".frame(width: 400, height: 124)"), decls: "state items = []", state: ["items": .list([.record(["id": .int(1)]), .record(["id": .int(2)])])],
        inputs: [.act(legacy: { _ in }, loom: { view in
            guard let lv = view as? LoomView, let layer = lv.layer else { return }
            let k = legacySteps(config, first, env: Runner.env(dark: false))
            guard lv.beginReveal(at: CGPoint(x: 200, y: 31), direction: -1) else { print("swipe: beginReveal failed"); return }
            for t in first.drags { lv.updateReveal(translation: -t, velocity: 0) }
            lv.endReveal(translation: -160, velocity: 0)
            let deadline = Date().addingTimeInterval(4)
            while Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                guard let s = lv.revealSession else { break }
                if let r = s.rest, r.motion.isAtRest, CACurrentMediaTime() > r.time + 0.05 { break }
            }
            guard lv.beginReveal(at: CGPoint(x: 200, y: 93), direction: -1) else { print("swipe: second beginReveal failed"); return }
            lv.updateReveal(translation: 0, velocity: 0)
            waitForKeyframes(lv.closingReveals.first)
            if lv.closingReveals.count != 1 { print("swipe: expected one closing row, got \(lv.closingReveals.count)") }
            let begin = revealAnimations(layer).map(\.beginTime).max() ?? layer.convertTime(CACurrentMediaTime(), from: nil)
            lv.revealSession?.generation += 1
            for s in lv.closingReveals { s.generation += 1 }
            layer.speed = 0
            layer.timeOffset = begin + Double(k) / 120
        })])
    }

    static func frames(_ name: String, _ config: SwipeConfig, _ script: SwipeScript) -> [LabVariant] {
        [0.0, 0.25, 0.5, 0.75, 1.0].map { f in
            var s = script
            s.fraction = f
            return variant("\(name)-\(Int(f * 100))", config, s)
        }
    }

    static func variants() -> [LabVariant] {
        var out: [LabVariant] = [
            variant("drag-40", chat, SwipeScript(direction: -1, drags: [20, 40])),
            variant("drag-120", chat, SwipeScript(direction: -1, drags: [60, 120])),
            variant("open", chat, SwipeScript(direction: -1, drags: [80, 160], release: true)),
            variant("armed", chat, SwipeScript(direction: -1, drags: [120, 240, 330])),
            variant("rubber-negative", chat, SwipeScript(direction: -1, drags: [-15, -30])),
            variant("leading-60", chat, SwipeScript(direction: 1, drags: [30, 60])),
            variant("leading-open", chat, SwipeScript(direction: 1, drags: [40, 80], release: true)),
            variant("destructive-120", destructive, SwipeScript(direction: -1, drags: [60, 120])),
            variant("destructive-armed", destructive, SwipeScript(direction: -1, drags: [200, 390])),
            variant("pills-100", pills, SwipeScript(direction: -1, drags: [50, 100])),
            variant("pills-open", pills, SwipeScript(direction: -1, drags: [100, 200], release: true)),
            variant("pills-armed", pills, SwipeScript(direction: -1, drags: [200, 330])),
            variant("pills-icons-open", pillsIcons, SwipeScript(direction: -1, drags: [100, 200], release: true)),
        ]
        out += [0, 2, 5, 7, 10].map { (k: Int) in
            variant("drag-spring-\(k)", chat, SwipeScript(direction: -1, drags: [60, 120], steps: k))
        }
        out += [0.0, 0.25, 0.5, 0.75, 1.0].map(otherClose)
        out += frames("settle-open", chat, SwipeScript(direction: -1, drags: [50, 100], release: true))
        out += frames("settle-close", chat, SwipeScript(direction: -1, drags: [20, 40], release: true))
        out += frames("fill", chat, SwipeScript(direction: -1, drags: [120, 240, 330], release: true))
        out += frames("destructive-commit", destructive, SwipeScript(direction: -1, drags: [200, 390], release: true))
        return out
    }
}

enum SwipePerf {
    static let rows = 20
    static let rowHeight: CGFloat = 62
    static let dragEvents = Int(ProcessInfo.processInfo.environment["SWIPE_EVENTS"] ?? "") ?? 100

    final class LegacyRow: View {
        let container = View()
        lazy var reveal: RevealOptionsController = {
            let c = RevealOptionsController(hostView: self, configuration: .chatList)
            c.offsetUpdated = { [weak self] offset in self?.container.setFrameOrigin(NSPoint(x: offset, y: 0)) }
            c.surfaceHost = container
            c.optionSelected = { [weak self] option, _ in self?.selected(option) }
            return c
        }()

        func selected(_ option: RevealOption) {
            let specs = SwipeScene.chat.trailing
            guard Int(option.key) < specs.count, specs[Int(option.key)].fill else {
                reveal.setOpened(false, animated: true)
                return
            }
            reveal.animateFill(completion: { [weak self] in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    guard let self = self, self.reveal.isFilling else { return }
                    self.reveal.settleClosed(animated: true)
                }
            })
        }

        init(width: CGFloat, env: LabEnv) {
            super.init(frame: NSRect(x: 0, y: 0, width: width, height: SwipePerf.rowHeight))
            backgroundColor = env.palette.background
            container.frame = bounds
            let avatar = View(frame: NSRect(x: 10, y: 9, width: 44, height: 44))
            avatar.backgroundColor = env.palette.accent
            let bar = View(frame: NSRect(x: 74, y: 25, width: 160, height: 12))
            bar.backgroundColor = env.palette.grayText
            container.addSubview(avatar)
            container.addSubview(bar)
            addSubview(container)
            reveal.surface = RevealOptionsSurface(color: env.palette.grayHighlight, cornerRadius: 14, frame: bounds.insetBy(dx: 3, dy: 3))
            reveal.setOptions(left: SwipeLegacy.options(SwipeScene.chat.leading, env: env), right: SwipeLegacy.options(SwipeScene.chat.trailing, env: env))
            reveal.updateLayout(size: bounds.size)
        }

        required init?(coder: NSCoder) { fatalError() }
        required init(frame frameRect: NSRect) { fatalError() }
    }

    struct Driver {
        var begin: () -> Void
        var update: (CGFloat) -> Void
        var end: (CGFloat) -> Void
        var close: () -> Void
    }

    static func processCPU() -> Double { PerfSide.cpuMS() }

    static func median(_ v: [Double]) -> Double {
        let s = v.sorted()
        return s.isEmpty ? 0 : s[s.count / 2]
    }

    static func pumpPaced(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.current.run(mode: .default, before: min(end, Date().addingTimeInterval(1.0 / 240))) }
    }

    static func side(_ side: String) {
        let env = Runner.env(dark: false)
        let size = NSSize(width: 400, height: rowHeight * CGFloat(rows))
        let host = LabSide(origin: NSPoint(x: 40, y: 40), size: size, env: env)
        var driver: Driver
        var second: Driver
        var legacyRows: [LegacyRow] = []
        var fonts: [NSFont] = []
        weak var weakLoom: LoomView?
        if side == "legacy" {
            let canvas = LabCanvas(frame: NSRect(origin: .zero, size: size))
            for i in 0..<rows {
                let row = LegacyRow(width: size.width, env: env)
                row.setFrameOrigin(NSPoint(x: 0, y: CGFloat(i) * rowHeight))
                canvas.addSubview(row)
                legacyRows.append(row)
            }
            host.install(canvas)
            func make(_ row: LegacyRow) -> Driver {
                Driver(begin: { row.reveal.begin(direction: -1) }, update: { row.reveal.update(translation: -$0) }, end: { row.reveal.end(translation: -$0, cancelled: false) }, close: { row.reveal.settleClosed(animated: true) })
            }
            driver = make(legacyRows[3])
            second = make(legacyRows[8])
        } else {
            let source = "state items = []\n" + SwipeScene.loom(SwipeScene.chat).replacingOccurrences(of: ".frame(width: 400, height: 62)", with: ".frame(width: 400, height: \(Int(size.height)))")
            guard let doc = try? LabLoom.compile(source), let decoded = try? Document(data: Data(doc.encoded())) else { print("compile failed"); return }
            var lvRef: LoomView?
            autoreleasepool {
                let lv = LabLoom.make(decoded, env: env, size: size, state: ["items": .list((0..<rows).map { .record(["id": .int($0)]) })])
                host.loomView = lv
                host.install(lv)
                lv.updateNow()
                weakLoom = lv
                lvRef = lv
            }
            let lv = lvRef!
            lvRef = nil
            for spec in SwipeScene.chat.leading + SwipeScene.chat.trailing { _ = spec.icon.flatMap { env.images.image($0) } }
            fonts = [NSFont.systemFont(ofSize: 11, weight: .medium), NSFont.systemFont(ofSize: 13, weight: .medium)]
            func make(_ row: Int) -> Driver {
                let p = CGPoint(x: 200, y: rowHeight * CGFloat(row) + 31)
                return Driver(begin: { [unowned lv] in lv.beginReveal(at: p, direction: -1) }, update: { [unowned lv] in lv.updateReveal(translation: -$0) }, end: { [unowned lv] in lv.endReveal(translation: -$0) }, close: { [unowned lv] in lv.closeReveal(animated: true) })
            }
            driver = make(3)
            second = make(8)
        }
        if ProcessInfo.processInfo.environment["SWIPE_WARM"] != nil, let root = host.canvas.layer {
            let l = CALayer()
            root.addSublayer(l)
            let k = CAKeyframeAnimation(keyPath: "position")
            k.values = (0..<200).map { NSValue(point: CGPoint(x: $0, y: 0)) }
            k.keyTimes = (0..<200).map { NSNumber(value: Double($0) / 199) }
            k.duration = 0.2
            l.add(k, forKey: "warm")
            let o = CAKeyframeAnimation(keyPath: "opacity")
            o.values = (0..<200).map { NSNumber(value: Float($0) / 199) }
            o.duration = 0.2
            l.add(o, forKey: "warm2")
            autoreleasepool { CATransaction.flush() }
            pumpPaced(0.4)
            l.removeFromSuperlayer()
        }
        autoreleasepool { CATransaction.flush() }
        pumpPaced(0.5)
        let cb = processCPU()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let idleBase = processCPU() - cb
        let mem0 = PerfSide.footprintKB()
        let malloc0 = PerfSide.mallocKB()

        var lastKInstr = 0.0
        func timed(_ f: () -> Void) -> Double {
            let i0 = PerfSide.counts().0
            let t = CACurrentMediaTime()
            autoreleasepool {
                f()
                CATransaction.flush()
            }
            let ms = (CACurrentMediaTime() - t) * 1000
            lastKInstr = (PerfSide.counts().0 - i0) * 1000
            return ms
        }

        func drag(to final: CGFloat, events: Int) -> (perEvent: [Double], mainCPU: Double, processCPU: Double, eventKInstr: [Double], mainMInstr: Double) {
            let m0 = ImageListScroll.mainThreadCPU(), p0 = processCPU(), i0 = PerfSide.counts().0
            var times: [Double] = []
            var instr: [Double] = []
            times.append(timed(driver.begin))
            if ProcessInfo.processInfo.environment["SWIPE_MEMTRACE"] != nil { pumpPaced(0.05); print("trace afterBegin malloc=\(PerfSide.mallocKB() - malloc0) fp=\(PerfSide.footprintKB() - mem0)") }
            for i in 1...events {
                let t = final * CGFloat(i) / CGFloat(events)
                times.append(timed { driver.update(t) })
                instr.append(lastKInstr)
                pumpPaced(1.0 / 120)
            }
            return (times, ImageListScroll.mainThreadCPU() - m0, processCPU() - p0, instr, PerfSide.counts().0 - i0)
        }

        func settle(_ seconds: Double) -> (mainCPU: Double, processCPU: Double, mainMInstr: Double) {
            let m0 = ImageListScroll.mainThreadCPU(), p0 = processCPU(), i0 = PerfSide.counts().0
            pumpPaced(seconds)
            return (ImageListScroll.mainThreadCPU() - m0, processCPU() - p0, PerfSide.counts().0 - i0)
        }

        let trace = ProcessInfo.processInfo.environment["SWIPE_MEMTRACE"] != nil
        let open = drag(to: 120, events: dragEvents)
        if trace { print("trace afterDrag malloc=\(PerfSide.mallocKB() - malloc0) fp=\(PerfSide.footprintKB() - mem0)") }
        let release = timed { driver.end(120) }
        let releaseKInstr = lastKInstr
        if trace { pumpPaced(0.05); print("trace afterRelease malloc=\(PerfSide.mallocKB() - malloc0) fp=\(PerfSide.footprintKB() - mem0)") }
        let openSettle = settle(1.6)
        if trace { print("trace afterSettle malloc=\(PerfSide.mallocKB() - malloc0) fp=\(PerfSide.footprintKB() - mem0)") }
        let memory = PerfSide.footprintKB() - mem0
        let mallocOpen = PerfSide.mallocKB() - malloc0
        let c0 = processCPU(), ii0 = PerfSide.counts().0
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let idleOpen = processCPU() - c0, idleOpenKInstr = (PerfSide.counts().0 - ii0) * 1000
        let closeCall = timed(driver.close)
        let closeKInstr = lastKInstr
        let closeSettle = settle(1.6)
        let armed = drag(to: 330, events: dragEvents)
        let armedRelease = timed { driver.end(330) }
        let armedReleaseKInstr = lastKInstr
        let fillSettle = settle(2.5)
        let c1 = processCPU()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let idle = processCPU() - c1
        let mem1 = PerfSide.footprintKB()
        let malloc1 = PerfSide.mallocKB()
        second.begin()
        for i in 1...dragEvents {
            second.update(120 * CGFloat(i) / CGFloat(dragEvents))
            pumpPaced(1.0 / 120)
        }
        second.end(120)
        pumpPaced(1.6)
        let memory2 = PerfSide.footprintKB() - mem1
        let mallocSecond = PerfSide.mallocKB() - malloc1

        print("perf dragEventMedian=\(median(Array(open.perEvent.dropFirst())))")
        print("perf dragEventMax=\(open.perEvent.dropFirst().max() ?? 0)")
        print("perf begin=\(open.perEvent.first ?? 0)")
        print("perf dragMainCPU=\(open.mainCPU)")
        print("perf dragProcessCPU=\(open.processCPU)")
        print("perf release=\(release)")
        print("perf settleMainCPU=\(openSettle.mainCPU)")
        print("perf settleProcessCPU=\(openSettle.processCPU)")
        print("perf openMemory=\(memory)")
        print("perf idleOpenCPU=\(idleOpen)")
        print("perf closeCall=\(closeCall)")
        print("perf closeMainCPU=\(closeSettle.mainCPU)")
        print("perf armedEventMedian=\(median(Array(armed.perEvent.dropFirst())))")
        print("perf armedMainCPU=\(armed.mainCPU)")
        print("perf armedProcessCPU=\(armed.processCPU)")
        print("perf armedRelease=\(armedRelease)")
        print("perf fillMainCPU=\(fillSettle.mainCPU)")
        print("perf fillProcessCPU=\(fillSettle.processCPU)")
        print("perf idleCPU=\(idle)")
        print("perf openMemorySecond=\(memory2)")
        print("perf idleBaseCPU=\(idleBase)")
        print("perf idleOpenKInstr=\(idleOpenKInstr)")
        print("perf openMalloc=\(mallocOpen)")
        print("perf openMallocSecond=\(mallocSecond)")
        print("perf dragEventKInstr=\(median(open.eventKInstr))")
        print("perf dragMainMInstr=\(open.mainMInstr)")
        print("perf releaseKInstr=\(releaseKInstr)")
        print("perf settleMainMInstr=\(openSettle.mainMInstr)")
        print("perf closeKInstr=\(closeKInstr)")
        print("perf closeMainMInstr=\(closeSettle.mainMInstr)")
        print("perf armedEventKInstr=\(median(armed.eventKInstr))")
        print("perf armedMainMInstr=\(armed.mainMInstr)")
        print("perf armedReleaseKInstr=\(armedReleaseKInstr)")
        print("perf fillMainMInstr=\(fillSettle.mainMInstr)")
        legacyRows.removeAll()
        fonts.removeAll()
        if side == "loom" {
            autoreleasepool { host.close() }
            pump(0.3)
            print("perf released=\(weakLoom == nil ? 1 : 0)")
        }
    }

    static let keys: [(String, String)] = [
        ("begin", "ms"), ("dragEventMedian", "ms"), ("dragEventMax", "ms"), ("dragMainCPU", "ms / 100 events"), ("dragProcessCPU", "ms / 100 events"),
        ("release", "ms"), ("settleMainCPU", "ms / 1.6 s"), ("settleProcessCPU", "ms / 1.6 s"), ("openMemory", "KB"), ("idleOpenCPU", "ms / 2 s"),
        ("closeCall", "ms"), ("closeMainCPU", "ms / 1.6 s"),
        ("armedEventMedian", "ms"), ("armedMainCPU", "ms / 100 events"), ("armedProcessCPU", "ms / 100 events"), ("armedRelease", "ms"),
        ("fillMainCPU", "ms / 2.5 s"), ("fillProcessCPU", "ms / 2.5 s"), ("idleCPU", "ms / 2 s"), ("openMemorySecond", "KB"), ("idleOpenKInstr", "K instr main / 2 s"), ("idleBaseCPU", "ms / 2 s before the swipe"), ("openMalloc", "KB malloc in use"), ("openMallocSecond", "KB malloc in use"),
        ("dragEventKInstr", "K instr main"), ("dragMainMInstr", "M instr main / 100 events"), ("releaseKInstr", "K instr main"), ("settleMainMInstr", "M instr main / 1.6 s"),
        ("closeKInstr", "K instr main"), ("closeMainMInstr", "M instr main / 1.6 s"), ("armedEventKInstr", "K instr main"), ("armedMainMInstr", "M instr main / 100 events"),
        ("armedReleaseKInstr", "K instr main"), ("fillMainMInstr", "M instr main / 2.5 s"), ("released", ""),
    ]

    static func report(runs: Int) -> [String] {
        var all: [String: [String: [Double]]] = [:]
        for _ in 0..<runs {
            for side in ["legacy", "loom"] {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
                p.arguments = ["--swipe-perf-side", side]
                let pipe = Pipe()
                p.standardOutput = pipe
                try? p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where line.hasPrefix("perf ") {
                    let kv = line.dropFirst(5).split(separator: "=")
                    if kv.count == 2, let d = Double(kv[1]) { all[side, default: [:]][String(kv[0]), default: []].append(d) }
                }
            }
        }
        #if DEBUG
        let build = "Debug"
        #else
        let build = "Release"
        #endif
        var lines = ["swipe perf (\(build), \(rows) rows, chat list options, \(runs) runs, medians): legacy RevealOptionsController vs Loom .reveal"]
        for (k, unit) in keys {
            let l = median(all["legacy"]?[k] ?? []), m = median(all["loom"]?[k] ?? [])
            if k == "released" {
                lines.append("  loom view released: \(m == 1 ? "yes" : "NO")")
                continue
            }
            lines.append(String(format: "  %@: %.3f vs %.3f %@", k, l, m, unit))
        }
        return lines
    }
}

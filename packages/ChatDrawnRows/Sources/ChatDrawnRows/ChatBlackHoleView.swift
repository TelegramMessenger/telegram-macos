import Cocoa
import LoomCore
import LoomUI
import QuartzCore
import PlatformServices
import ChatModeTypes

public final class ChatBlackHoleEffect {
    private struct Glyph {
        let character: String
        let line: CTLine
        let width: CGFloat
        let lift: CGFloat
    }

    private struct Slot {
        let glyph: Glyph
        let x: CGFloat
        let baseline: CGFloat
        let isLetter: Bool
        var center: CGPoint { CGPoint(x: x + glyph.width / 2, y: baseline - glyph.lift) }
        var present = true
        var previous: Glyph?
        var rolled: CFTimeInterval = -10
    }

    private struct Faller {
        let glyph: Glyph
        var position: CGPoint
        var velocity = CGVector(dx: 0, dy: 0)
        var age: CFTimeInterval = 0
        var trail: [CGPoint] = []
        var spiral: (radius: CGFloat, angle: CGFloat, radial: CGFloat, tangential: CGFloat)?
        var exposure: CGFloat = 0
    }

    private struct Arrival {
        let slot: Int
        var position: CGPoint
        var velocity = CGVector(dx: 0, dy: 0)
        var age: CFTimeInterval = 0
    }

    private struct Particle {
        var position: CGPoint
        var velocity: CGVector
        let target: CGPoint?
        let size: CGFloat
        let color: Int
        let life: CFTimeInterval
        let delay: CFTimeInterval
    }

    private struct Spark {
        var position: CGPoint
        var velocity: CGVector
        var age: CFTimeInterval = 0
        let life: CFTimeInterval
        let size: CGFloat
        let color: Int
    }

    private enum Phase {
        case running
        case draining
        case collapsing(CFTimeInterval)
        case bang(CFTimeInterval)
        case finished
    }

    private struct Completion {
        let headline: String
        let subtitle: String
        let headlineLine: CTLine
        let subtitleLine: CTLine
        let shape: CGPath
        let check: CGPath
        let strokeWidth: CGFloat
        let scene: LoomRecord
    }

    public static let gravity: CGFloat = 5.9e6
    public static let bow: CGFloat = 64
    public static let diskReach: CGFloat = 7
    public static let orbit: CGFloat = 330
    public static let inflow: CGFloat = 17
    public static let braking: CGFloat = 170
    public static let spinDirection: CGFloat = -1
    public static let substep: CFTimeInterval = 1.0 / 960.0
    public static let arrivalStiffness: CGFloat = 300
    public static let arrivalDamping: CGFloat = 24
    public static let trailLength = 10
    public static let particleCount = 900
    public static let targetCount = 620
    public static let pointerGravity: CGFloat = 1.2e6
    public static let pointerSoftening: CGFloat = 10
    public static let pointerNear: CGFloat = 70
    public static let pointerReach: CGFloat = 140
    public static let pointerExposure: CGFloat = 0.7
    public static let pointerDustGain: CGFloat = 0.35

    private let disk: ChatBlackHoleDiskSurface
    private let glyphs: ChatBlackHoleGlyphSurface
    private let registry: LoomHostText

    public let view: LoomView
    public let fadeIn: Double
    public let fadeOut: Double
    private let firstCapture: Double
    private let windup: Double
    private let captureInterval: Double
    private let drainInterval: Double
    private let cyclePause: Double
    private let rebuildDelay: Double
    private let dotsInterval: Double
    private let collapseDuration: Double
    private let formDelay: Double
    private let revealAt: Double
    private let revealDuration: Double
    private let shimmerPeriod: Double
    private let shimmerWidth: CGFloat
    private let rollDuration: Double
    private var holeCenter = CGPoint.zero
    private var unit: CGFloat = 0
    private var badgeRadius: CGFloat = 0
    private var textOrigin = CGPoint.zero
    private var subtitleOrigin = CGPoint.zero
    private var textWidth: CGFloat = 0
    private var particleColors: [NSColor] = []

    private var text = ""
    private var subtitle = ""
    private var dotted = false
    private var font: NSFont = .medium(13)
    private var subtitleFont: NSFont = .normal(12)
    private var color: NSColor = .textColor
    private var subtitleColor: NSColor = .secondaryLabelColor
    private var slots: [Slot] = []
    private var subtitleSlots: [Slot] = []
    private var dot: Glyph?
    private var fallers: [Faller] = []
    private var arrivals: [Arrival] = []
    private var rebuilds: [(slot: Int, at: CFTimeInterval)] = []
    private var drainBuffer: [(glyph: Glyph, position: CGPoint)] = []
    private var particles: [Particle] = []
    private var sparks: [Spark] = []
    private var drainTotal = 0
    private var swallowed = 0
    private var emitDebt: CGFloat = 0
    private var completion: Completion?
    private var completionAge: CFTimeInterval = 0
    private var phase: Phase = .running
    private var feed: CGFloat = 0
    private var cancelTicker: (() -> Void)?
    private var last = CACurrentMediaTime()
    private var clock: CFTimeInterval = 0
    private var nextCapture: CFTimeInterval
    private var cursor = -1
    private var seed: UInt64 = 0x9E3779B97F4A7C15
    public var pointer: CGPoint?
    public private(set) var running = false
    public var onFinished: (() -> Void)?

    private static let installsWindowObserver: Void = {
        LoomPlugins.register { _, document in
            document.meta["blackHolePresentation"]?.isTruthy == true ? ChatBlackHoleWindowObserver() : nil
        }
    }()

    public init?(frame: NSRect, document: Document) {
        _ = Self.installsWindowObserver
        let registry = LoomHostText(keepsTextForRegistration: true)
        let disk = ChatBlackHoleDiskSurface()
        let glyphs = ChatBlackHoleGlyphSurface()
        let view = LoomView(document: document, frame: frame, layers: { element in
            switch element.style.image {
            case "blackHole:disk": return disk
            case "blackHole:glyphs": return glyphs
            default: return nil
            }
        }, trust: .app, rendersInitially: false, hostTextRegistry: registry)
        guard case let .record(motion)? = view.runtime.value(of: "motion") else { return nil }
        func duration(_ name: String) -> Double {
            max(0.001, motion[name]?.asFiniteDouble ?? 0)
        }
        self.view = view
        self.disk = disk
        self.glyphs = glyphs
        self.registry = registry
        fadeIn = duration("fadeIn")
        fadeOut = duration("fadeOut")
        firstCapture = duration("firstCapture")
        nextCapture = firstCapture
        windup = duration("windup")
        captureInterval = duration("capture")
        drainInterval = duration("drain")
        cyclePause = duration("pause")
        rebuildDelay = duration("rebuild")
        dotsInterval = duration("dotInterval")
        collapseDuration = duration("collapse")
        formDelay = duration("form")
        revealAt = duration("reveal")
        revealDuration = duration("revealDuration")
        shimmerPeriod = duration("shimmerPeriod")
        shimmerWidth = duration("shimmerWidth")
        rollDuration = duration("roll")
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.passesThroughUnpainted = true
        view.hostedLayerFilter = { $0.style.image == "blackHole:disk" || $0.style.image == "blackHole:glyphs" }
        view.plugin(ChatBlackHoleWindowObserver.self)?.changed = { [weak self] window in
            guard let self else { return }
            self.view.adoptBacking(of: window)
            if window == nil {
                self.stopTicker()
            } else if self.running, !self.isFinished {
                self.startTicker()
            }
        }
        glyphs.effect = self
    }

    deinit {
        cancelTicker?()
    }

    private var horizon: CGFloat {
        return unit * 2.6
    }

    private var reach: CGFloat {
        return unit * ChatBlackHoleEffect.diskReach
    }

    public var isRunning: Bool {
        if case .running = phase {
            return true
        }
        return false
    }

    public func configure(_ facts: Value, headline: String, subtitle: String, font: NSFont, subtitleFont: NSFont, color: NSColor, subtitleColor: NSColor) {
        guard isRunning, view.handle("configure", [facts, .string(headline)]),
              case let .record(scene)? = view.runtime.value(of: "scene"),
              let text = view.runtime.value(of: "title")?.asString else { return }
        func metric(_ name: String) -> CGFloat { scene[name]?.asFiniteDouble ?? 0 }
        dotted = view.runtime.value(of: "dots")?.isTruthy == true
        holeCenter = CGPoint(x: metric("cx"), y: metric("cy"))
        badgeRadius = metric("badge")
        unit = metric("unit")
        disk.unit = unit
        disk.color = color
        disk.accent = subtitleColor
        particleColors = [color, color, subtitleColor]
        let origin = CGPoint(x: metric("textX"), y: metric("textY"))
        let second = CGPoint(x: origin.x, y: metric("subtitleY"))
        let width = metric("textWidth")
        let changed = text != self.text || font != self.font || color != self.color || subtitleFont != self.subtitleFont || subtitleColor != self.subtitleColor
        if changed || origin != textOrigin || second != subtitleOrigin || width != textWidth {
            self.text = text
            self.subtitle = subtitle
            self.font = font
            self.subtitleFont = subtitleFont
            self.color = color
            self.subtitleColor = subtitleColor
            textOrigin = origin
            subtitleOrigin = second
            textWidth = width
            rebuild()
        } else {
            updateSubtitle(subtitle)
        }
        glyphs.invalidate()
    }

    public func updateSubtitle(_ subtitle: String) {
        guard isRunning, subtitle != self.subtitle else { return }
        self.subtitle = subtitle
        let previous = subtitleSlots
        subtitleSlots = layoutSlots(subtitle, font: subtitleFont, color: subtitleColor, origin: subtitleOrigin)
        roll(from: previous)
        glyphs.invalidate()
    }

    private func roll(from previous: [Slot]) {
        guard cancelTicker != nil else { return }
        let offset = subtitleSlots.count - previous.count
        for index in subtitleSlots.indices {
            let old = index - offset
            let before = previous.indices.contains(old) ? previous[old].glyph : nil
            if before?.character != subtitleSlots[index].glyph.character {
                subtitleSlots[index].previous = before
                subtitleSlots[index].rolled = clock
            }
        }
    }

    public func setRunning(_ running: Bool) {
        self.running = running
        if running {
            startTicker()
        } else if isRunning {
            stopTicker()
            reset()
        }
        view.updateNow()
        disk.render()
        glyphs.invalidate()
    }

    private func startTicker() {
        guard cancelTicker == nil, !Platform.current.accessibility.reduceMotion else {
            return
        }
        last = CACurrentMediaTime()
        cancelTicker = view.loomFrames(maxFps: 0) { [weak self] _ in
            self?.advance()
        }
    }

    private func stopTicker() {
        cancelTicker?()
        cancelTicker = nil
    }

    public func finish(headline: String, subtitle: String, font: NSFont, subtitleFont: NSFont, color: NSColor, subtitleColor: NSColor) {
        guard isRunning else {
            return
        }
        prepareCompletion(headline: headline, subtitle: subtitle, font: font, subtitleFont: subtitleFont, color: color, subtitleColor: subtitleColor)
        rebuilds.removeAll()
        for arrival in arrivals {
            slots[arrival.slot].present = true
        }
        arrivals.removeAll()
        var items: [(glyph: Glyph, position: CGPoint)] = []
        for slot in slots + subtitleSlots where slot.present && slot.isLetter {
            items.append((slot.glyph, slot.center))
        }
        if dotted, let dot, let last = slots.last {
            for index in 0 ..< dotCount {
                items.append((dot, CGPoint(x: last.x + last.glyph.width + CGFloat(index) * dot.width + dot.width / 2, y: last.baseline - dot.lift)))
            }
        }
        items.sort { hypot($0.position.x - holeCenter.x, $0.position.y - holeCenter.y) < hypot($1.position.x - holeCenter.x, $1.position.y - holeCenter.y) }
        drainBuffer = items
        drainTotal = items.count + fallers.count
        swallowed = 0
        emitDebt = 0
        phase = .draining
        nextCapture = clock
        if running, view.window != nil {
            startTicker()
        }
        publishCompletion()
        if cancelTicker == nil {
            drainBuffer.removeAll()
            phase = .finished
            revealCompletion(animated: false)
            onFinished?()
        }
        glyphs.invalidate()
    }

    private var isFinished: Bool {
        if case .finished = phase {
            return true
        }
        return false
    }

    private var dotCount: Int {
        return cancelTicker != nil ? Int(clock / dotsInterval) % 3 + 1 : 3
    }

    public func resetPresentation() {
        stopTicker()
        onFinished = nil
        running = false
        phase = .running
        pointer = nil
        clock = 0
        nextCapture = firstCapture
        completion = nil
        completionAge = 0
        drainTotal = 0
        swallowed = 0
        emitDebt = 0
        feed = 0
        dotted = false
        textWidth = 0
        reset()
        registry.unregister("headline")
        registry.unregister("subtitle")
        view.handle("resetPresentation")
        view.updateNow()
    }

    private func reset() {
        fallers.removeAll()
        arrivals.removeAll()
        rebuilds.removeAll()
        particles.removeAll()
        sparks.removeAll()
        drainBuffer.removeAll()
        for index in slots.indices { slots[index].present = true }
        cursor = -1
    }

    private func glyph(_ string: String, font: NSFont, color: NSColor, width: CGFloat? = nil) -> Glyph? {
        guard let line = ChatTextSpans(string, color: color, font: font).singleLine?.host.lines.first else { return nil }
        return Glyph(character: string, line: line, width: width ?? CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)), lift: font.xHeight / 2)
    }

    private func layoutSlots(_ text: String, font: NSFont, color: NSColor, origin: CGPoint) -> [Slot] {
        guard let full = ChatTextSpans(text, color: color, font: font).singleLine?.host.lines.first else { return [] }
        var result: [Slot] = []
        var offset = 0
        var x = CTLineGetOffsetForStringIndex(full, offset, nil)
        let limit = textWidth > 0 ? textWidth : .greatestFiniteMagnitude
        let baseline = origin.y + font.ascender
        for character in text {
            let string = String(character)
            offset += string.utf16.count
            let end = CTLineGetOffsetForStringIndex(full, offset, nil)
            if end > limit {
                break
            }
            guard let item = glyph(string, font: font, color: color, width: max(0, end - x)) else { return [] }
            result.append(Slot(glyph: item, x: origin.x + x, baseline: baseline, isLetter: !character.isWhitespace))
            x = end
        }
        return result
    }

    private func rebuild() {
        slots = layoutSlots(text, font: font, color: color, origin: textOrigin)
        subtitleSlots = layoutSlots(subtitle, font: subtitleFont, color: subtitleColor, origin: subtitleOrigin)
        dot = glyph(".", font: font, color: color)
        reset()
    }

    private var palette: [NSColor] { particleColors.isEmpty ? [color] : particleColors }

    private func random() -> CGFloat {
        seed ^= seed << 13
        seed ^= seed >> 7
        seed ^= seed << 17
        return CGFloat(seed % 1_000_000) / 1_000_000
    }

    private func advance() {
        let now = CACurrentMediaTime()
        let dt = min(1.0 / 20.0, now - last)
        last = now
        pointer = trackPointer()
        simulate(dt)
        disk.render()
        glyphs.drawFrame()
        if case .finished = phase {
            stopTicker()
            onFinished?()
        }
    }

    private func trackPointer() -> CGPoint? {
        guard let window = view.window, window.isVisible, let content = window.contentView else {
            return nil
        }
        let location = window.mouseLocationOutsideOfEventStream
        guard content.bounds.contains(content.convert(location, from: nil)) else {
            return nil
        }
        return view.convert(location, from: nil)
    }

    public static func pointerPull(at position: CGPoint, pointer: CGPoint?) -> CGVector {
        guard let pointer else {
            return CGVector(dx: 0, dy: 0)
        }
        let dx = pointer.x - position.x
        let dy = pointer.y - position.y
        let squared = dx * dx + dy * dy
        let reach = ChatBlackHoleEffect.pointerReach
        guard squared < reach * reach else {
            return CGVector(dx: 0, dy: 0)
        }
        let soft = ChatBlackHoleEffect.pointerSoftening
        let near = ChatBlackHoleEffect.pointerNear
        let t = max(0, min(1, (sqrt(squared) - near) / (reach - near)))
        let taper = 1 - t * t * (3 - 2 * t)
        let strength = ChatBlackHoleEffect.pointerGravity / pow(squared + soft * soft, 1.5) * taper
        return CGVector(dx: dx * strength, dy: dy * strength)
    }

    public static func pointerCloseness(at position: CGPoint, pointer: CGPoint?) -> CGFloat {
        guard let pointer else {
            return 0
        }
        let distance = hypot(pointer.x - position.x, pointer.y - position.y) / (ChatBlackHoleEffect.pointerSoftening * 2.5)
        return 1 / (1 + distance * distance)
    }

    public func simulate(_ dt: CFTimeInterval) {
        clock += dt
        switch phase {
        case .running:
            if running, clock >= nextCapture {
                nextCapture = clock + captureNext()
            }
        case .draining:
            if clock >= nextCapture, !drainBuffer.isEmpty {
                let item = drainBuffer.removeFirst()
                launch(item.glyph, at: item.position)
                nextCapture = clock + drainInterval
            }
            if drainBuffer.isEmpty, fallers.isEmpty {
                phase = .collapsing(clock)
            }
        case let .collapsing(start):
            let t = min(1, (clock - start) / collapseDuration)
            let ease = CGFloat(t * t * t)
            disk.unit = unit * (1 - 0.82 * ease)
            feed = 1.2 + 2.5 * ease
            if t >= 1 {
                bang()
            }
        case let .bang(start):
            let since = clock - start
            stepParticles(CGFloat(dt), since: since)
            let age = min(since, revealAt + revealDuration + 0.05)
            if age >= revealAt, completionAge != age {
                if completionAge == 0 { revealCompletion(animated: true) }
                completionAge = age
                completionLayer?.timeOffset = 1 + age - revealAt
            }
            if since > revealAt + revealDuration + 0.05, !particles.contains(where: { $0.target == nil }) {
                particles.removeAll()
                phase = .finished
            }
        case .finished:
            break
        }
        rebuilds.removeAll { pending in
            guard clock >= pending.at, isRunning else {
                return false
            }
            spawnArrival(pending.slot)
            return true
        }
        var remaining = dt
        while remaining > 1e-9 {
            let step = min(ChatBlackHoleEffect.substep, remaining)
            remaining -= step
            stepFallers(CGFloat(step))
            stepArrivals(CGFloat(step))
        }
        for index in fallers.indices {
            fallers[index].trail.append(fallers[index].position)
            if fallers[index].trail.count > ChatBlackHoleEffect.trailLength {
                fallers[index].trail.removeFirst()
            }
        }
        if case .collapsing = phase {
        } else {
            feed *= CGFloat(exp(-dt / 0.45))
        }
        emit(dt)
        stepSparks(CGFloat(dt))
        disk.time = clock
        disk.feed = feed
    }

    private var instability: CGFloat {
        switch phase {
        case .draining:
            return drainTotal > 0 ? min(1, CGFloat(swallowed) / CGFloat(drainTotal)) : 0
        case let .collapsing(start):
            return 1 + CGFloat(min(1, (clock - start) / collapseDuration))
        default:
            return 0
        }
    }

    private func emit(_ dt: CFTimeInterval) {
        let level = instability
        guard level > 0 else {
            disk.offset(.zero)
            return
        }
        feed = max(feed, min(1.4, level * 0.9))
        let rate = 10 + 240 * pow(min(1, level), 2) + 420 * max(0, level - 1)
        emitDebt += rate * CGFloat(dt)
        let colors = palette.count
        let edge = disk.unit * 2.6
        while emitDebt >= 1 {
            emitDebt -= 1
            let angle = random() * 2 * .pi
            let speed = (50 + random() * 120) * (0.8 + min(1, level) * 0.9)
            let swirl = ChatBlackHoleEffect.spinDirection * speed * 0.6
            let ux = cos(angle)
            let uy = sin(angle)
            let start = CGPoint(x: holeCenter.x + ux * edge * 1.15, y: holeCenter.y + uy * edge * 1.15)
            sparks.append(Spark(position: start, velocity: CGVector(dx: ux * speed - uy * swirl, dy: (uy * speed + ux * swirl) * 0.45), life: 0.22 + Double(random()) * 0.3, size: 0.35 + random() * 0.4, color: Int(random() * CGFloat(colors)) % colors))
        }
        let amplitude = max(0, level - 0.55) * 0.45
        disk.offset(CGPoint(x: amplitude * CGFloat(sin(clock * 71) + 0.6 * sin(clock * 113 + 1.3)), y: amplitude * CGFloat(cos(clock * 83) + 0.6 * sin(clock * 127 + 0.4))))
    }

    private func stepSparks(_ dt: CGFloat) {
        let drag = exp(-2.6 * dt)
        var index = 0
        while index < sparks.count {
            sparks[index].age += CFTimeInterval(dt)
            if sparks[index].age > sparks[index].life {
                sparks.swapAt(index, sparks.count - 1)
                sparks.removeLast()
                continue
            }
            let nudge = ChatBlackHoleEffect.pointerPull(at: sparks[index].position, pointer: pointer)
            sparks[index].velocity.dx = sparks[index].velocity.dx * drag + nudge.dx * ChatBlackHoleEffect.pointerDustGain * dt
            sparks[index].velocity.dy = sparks[index].velocity.dy * drag + nudge.dy * ChatBlackHoleEffect.pointerDustGain * dt
            sparks[index].position.x += sparks[index].velocity.dx * dt
            sparks[index].position.y += sparks[index].velocity.dy * dt
            index += 1
        }
    }

    private func drawSparks(in context: CGContext) {
        guard !sparks.isEmpty else { return }
        let palette = self.palette
        context.saveGState()
        context.setLineCap(.round)
        for spark in sparks {
            let t = CGFloat(spark.age / spark.life)
            let alpha = (1 - t) * min(1, t * 6)
            guard alpha > 0.01 else {
                continue
            }
            ChatBlackHoleEffect.streak(at: spark.position, velocity: spark.velocity, width: spark.size, length: min(9, 1.5 + hypot(spark.velocity.dx, spark.velocity.dy) * 0.03), color: palette[spark.color % palette.count], alpha: alpha, in: context)
        }
        context.restoreGState()
    }

    private static func streak(at position: CGPoint, velocity: CGVector, width: CGFloat, length: CGFloat, color: NSColor, alpha: CGFloat, in context: CGContext) {
        let speed = hypot(velocity.dx, velocity.dy)
        let ux = speed > 0.001 ? velocity.dx / speed : 1
        let uy = speed > 0.001 ? velocity.dy / speed : 0
        let middle = CGPoint(x: position.x - ux * length * 0.45, y: position.y - uy * length * 0.45)
        let tail = CGPoint(x: position.x - ux * length, y: position.y - uy * length)
        context.setLineWidth(width * 0.7)
        context.setStrokeColor(color.withAlphaComponent(alpha * 0.3).cgColor)
        context.move(to: tail)
        context.addLine(to: middle)
        context.strokePath()
        context.setLineWidth(width)
        context.setStrokeColor(color.withAlphaComponent(alpha).cgColor)
        context.move(to: middle)
        context.addLine(to: position)
        context.strokePath()
    }

    private func captureNext() -> CFTimeInterval {
        guard let slot = slots.indices.first(where: { $0 > cursor && slots[$0].isLetter && slots[$0].present }) else {
            cursor = -1
            return cyclePause
        }
        cursor = slot
        slots[slot].present = false
        launch(slots[slot].glyph, at: slots[slot].center)
        rebuilds.append((slot, clock + rebuildDelay + Double(random()) * 0.15))
        let next = slots.indices.first(where: { $0 > slot && slots[$0].isLetter })
        let gap = next.map { slots[$0].x - slots[slot].x } ?? 0
        return captureInterval * Double(max(0.6, min(1.6, gap / 8)))
    }

    private func launch(_ glyph: Glyph, at position: CGPoint) {
        fallers.append(Faller(glyph: glyph, position: position))
    }

    private func spawnArrival(_ slot: Int) {
        let target = slots[slot].center
        let angle = -CGFloat.pi / 2 + (random() - 0.5) * 1.6
        let distance = 7 + random() * 6
        arrivals.append(Arrival(slot: slot, position: CGPoint(x: target.x + cos(angle) * distance, y: target.y + sin(angle) * distance)))
    }

    private func release(_ faller: inout Faller) {
        let dx = faller.position.x - holeCenter.x
        let dy = faller.position.y - holeCenter.y
        let r = max(1, hypot(dx, dy))
        let periapsis = max(0.3, min(6, ChatBlackHoleEffect.bow / r)) * (0.8 + random() * 0.4)
        let speed = sqrt(2 * ChatBlackHoleEffect.gravity * periapsis / (r * (r + periapsis)))
        let tx = -dy / r * ChatBlackHoleEffect.spinDirection
        let ty = dx / r * ChatBlackHoleEffect.spinDirection
        faller.velocity = CGVector(dx: tx * speed, dy: ty * speed)
    }

    private func stepFallers(_ dt: CGFloat) {
        var index = 0
        while index < fallers.count {
            var faller = fallers[index]
            let wasWinding = faller.age < windup
            faller.age += CFTimeInterval(dt)
            if faller.age < windup {
                fallers[index] = faller
                index += 1
                continue
            }
            if wasWinding {
                release(&faller)
            }
            let dx = holeCenter.x - faller.position.x
            let dy = holeCenter.y - faller.position.y
            let r = max(0.5, hypot(dx, dy))
            if r < horizon * 1.04 {
                fallers.remove(at: index)
                feed = min(1.6, feed + 0.4)
                swallowed += 1
                continue
            }
            if faller.spiral == nil, r < reach {
                let ux = -dx / r
                let uy = -dy / r
                let radial = faller.velocity.dx * ux + faller.velocity.dy * uy
                let tangential = -faller.velocity.dx * uy + faller.velocity.dy * ux
                faller.spiral = (r, atan2(uy, ux), radial, tangential + ChatBlackHoleEffect.spinDirection * abs(radial) * 0.6)
            }
            if var spiral = faller.spiral {
                let dilation = pow(max(0.05, 1 - horizon / spiral.radius), 0.6)
                let local = dt * dilation
                let orbit = ChatBlackHoleEffect.spinDirection * ChatBlackHoleEffect.orbit * pow(reach / spiral.radius, 0.5)
                let inflow = -ChatBlackHoleEffect.inflow * pow(reach / spiral.radius, 1.2)
                let rate = min(1, ChatBlackHoleEffect.braking * local)
                spiral.radial += (inflow - spiral.radial) * rate
                spiral.tangential += (orbit - spiral.tangential) * min(1, rate * 0.5)
                spiral.radius += spiral.radial * local
                spiral.angle += spiral.tangential / max(spiral.radius, 1) * local
                faller.spiral = spiral
                let ux = cos(spiral.angle)
                let uy = sin(spiral.angle)
                faller.position = CGPoint(x: holeCenter.x + ux * spiral.radius, y: holeCenter.y + uy * spiral.radius)
                faller.velocity = CGVector(dx: (ux * spiral.radial - uy * spiral.tangential) * dilation, dy: (uy * spiral.radial + ux * spiral.tangential) * dilation)
            } else {
                let pull = ChatBlackHoleEffect.gravity / (r * r)
                let nudge = ChatBlackHoleEffect.pointerPull(at: faller.position, pointer: pointer)
                let grip = CGFloat(exp(-Double(faller.exposure / ChatBlackHoleEffect.pointerExposure)))
                faller.exposure += ChatBlackHoleEffect.pointerCloseness(at: faller.position, pointer: pointer) * dt
                faller.velocity.dx += (dx / r * pull + nudge.dx * grip) * dt
                faller.velocity.dy += (dy / r * pull + nudge.dy * grip) * dt
                faller.position.x += faller.velocity.dx * dt
                faller.position.y += faller.velocity.dy * dt
            }
            if faller.age > 5 {
                fallers.remove(at: index)
                continue
            }
            fallers[index] = faller
            index += 1
        }
    }

    private func stepArrivals(_ dt: CGFloat) {
        var index = 0
        while index < arrivals.count {
            var arrival = arrivals[index]
            let target = slots[arrival.slot].center
            let ax = -ChatBlackHoleEffect.arrivalStiffness * (arrival.position.x - target.x) - ChatBlackHoleEffect.arrivalDamping * arrival.velocity.dx
            let ay = -ChatBlackHoleEffect.arrivalStiffness * (arrival.position.y - target.y) - ChatBlackHoleEffect.arrivalDamping * arrival.velocity.dy
            arrival.velocity.dx += ax * dt
            arrival.velocity.dy += ay * dt
            arrival.position.x += arrival.velocity.dx * dt
            arrival.position.y += arrival.velocity.dy * dt
            arrival.age += CFTimeInterval(dt)
            let settled = hypot(arrival.position.x - target.x, arrival.position.y - target.y) < 0.2 && hypot(arrival.velocity.dx, arrival.velocity.dy) < 3
            if settled || arrival.age > 1.5 {
                slots[arrival.slot].present = true
                arrivals.remove(at: index)
                continue
            }
            arrivals[index] = arrival
            index += 1
        }
    }

    private func finalTargets() -> [CGPoint] {
        guard let completion else {
            return []
        }
        let scale: CGFloat = 2
        let width = Int(view.bounds.width * scale)
        let height = Int(view.bounds.height * scale)
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            return []
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.setFillColor(NSColor.white.cgColor)
        context.fillEllipse(in: CGRect(x: holeCenter.x - badgeRadius, y: holeCenter.y - badgeRadius, width: badgeRadius * 2, height: badgeRadius * 2))
        context.setStrokeColor(NSColor.black.cgColor)
        strokeCheck(completion, in: context)
        fillOutlines(completion.headlineLine, at: CGPoint(x: textOrigin.x, y: textOrigin.y + font.ascender), in: context)
        fillOutlines(completion.subtitleLine, at: CGPoint(x: subtitleOrigin.x, y: subtitleOrigin.y + subtitleFont.ascender), in: context)
        guard let data = context.makeImage()?.dataProvider?.data as Data?, data.count == width * height else {
            return []
        }
        let pixels = [UInt8](data)
        let offsets = pixels.indices.filter { pixels[$0] > 140 }
        guard !offsets.isEmpty else { return [] }
        return (0 ..< min(ChatBlackHoleEffect.targetCount, offsets.count)).map { _ in
            let offset = offsets[Int(random() * CGFloat(offsets.count)) % offsets.count]
            return CGPoint(x: (CGFloat(offset % width) + 0.5) / scale, y: (CGFloat(offset / width) + 0.5) / scale)
        }
    }

    private func bang() {
        phase = .bang(clock)
        view.handle("explode")
        feed = 0
        disk.unit = unit
        let targets = finalTargets()
        particles.removeAll()
        let colors = palette.count
        for index in 0 ..< ChatBlackHoleEffect.particleCount {
            let angle = random() * 2 * .pi
            let target = index < targets.count ? targets[index] : nil
            let speed = (140 + pow(random(), 1.6) * 1100) * (target == nil ? 1 : 0.75)
            let squash: CGFloat = target == nil ? 0.42 : 0.55
            let backward: CGFloat = cos(angle) < 0 ? 0.3 : 1
            let delay = formDelay + Double(target.map { hypot($0.x - holeCenter.x, $0.y - holeCenter.y) } ?? 0) / 1100 + Double(random()) * 0.05
            particles.append(Particle(position: holeCenter, velocity: CGVector(dx: cos(angle) * speed * backward, dy: sin(angle) * speed * squash), target: target, size: target == nil ? 0.5 + random() * 1.1 : 0.55 + random() * 0.45, color: Int(random() * CGFloat(colors)) % colors, life: 0.5 + Double(random()) * 0.75, delay: delay))
        }
    }

    private func stepParticles(_ dt: CGFloat, since: CFTimeInterval) {
        var index = 0
        while index < particles.count {
            var particle = particles[index]
            let speed = hypot(particle.velocity.dx, particle.velocity.dy)
            let drag = exp(-(2.4 + speed * 0.011) * dt)
            let nudge = ChatBlackHoleEffect.pointerPull(at: particle.position, pointer: pointer)
            particle.velocity.dx = particle.velocity.dx * drag + nudge.dx * ChatBlackHoleEffect.pointerDustGain * dt
            particle.velocity.dy = particle.velocity.dy * drag + nudge.dy * ChatBlackHoleEffect.pointerDustGain * dt
            if let target = particle.target, since > particle.delay {
                let t = CGFloat(since - particle.delay)
                let grip = t < 0.5 ? t / 0.5 * t / 0.5 * (3 - 2 * t / 0.5) : 1
                let gain = 13 * grip
                let blend = 1 - exp(-dt * 20 * grip)
                particle.velocity.dx += ((target.x - particle.position.x) * gain - particle.velocity.dx) * blend
                particle.velocity.dy += ((target.y - particle.position.y) * gain - particle.velocity.dy) * blend
            }
            particle.position.x += particle.velocity.dx * dt
            particle.position.y += particle.velocity.dy * dt
            if particle.target == nil, since > particle.life {
                particles.remove(at: index)
                continue
            }
            particles[index] = particle
            index += 1
        }
    }

    private func prepareCompletion(headline: String, subtitle: String, font: NSFont, subtitleFont: NSFont, color: NSColor, subtitleColor: NSColor) {
        guard case let .record(scene)? = view.runtime.value(of: "scene"),
              case let .record(stamp)? = scene["stamp"], let stroke = stamp["stroke"]?.asFiniteDouble else { return }
        func point(_ name: String) -> CGPoint? {
            guard case let .list(values)? = stamp[name], values.count == 2,
                  let x = values[0].asFiniteDouble, let y = values[1].asFiniteDouble else { return nil }
            return CGPoint(x: holeCenter.x + x, y: holeCenter.y + y)
        }
        guard let start = point("start"), let join = point("join"), let end = point("end") else { return }
        let mark = CGMutablePath()
        mark.addLines(between: [start, join, end])
        let local = CGAffineTransform(translationX: badgeRadius - holeCenter.x, y: badgeRadius - holeCenter.y)
        let cutout = mark.copy(strokingWithWidth: stroke, lineCap: .round, lineJoin: .round, miterLimit: 10, transform: local)
        let shape = CGMutablePath()
        shape.addEllipse(in: CGRect(x: 0, y: 0, width: badgeRadius * 2, height: badgeRadius * 2))
        shape.addPath(cutout)
        guard let headlineLine = ChatTextSpans(headline, color: color, font: font).singleLine?.host.lines.first,
              let subtitleLine = ChatTextSpans(subtitle, color: subtitleColor, font: subtitleFont).singleLine?.host.lines.first else { return }
        completion = Completion(headline: headline, subtitle: subtitle, headlineLine: headlineLine,
                                subtitleLine: subtitleLine, shape: shape, check: mark, strokeWidth: stroke, scene: scene)
    }

    private func strokeCheck(_ completion: Completion, in context: CGContext) {
        context.setLineWidth(completion.strokeWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addPath(completion.check)
        context.strokePath()
    }

    private func publishCompletion() {
        guard let completion else { return }
        func register(_ id: String, _ text: String, line: CTLine, font: NSFont) -> Value {
            let lineHeight = font.ascender - font.descender
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            guard let layout = LoomHostTextLayout(lines: [line], origins: [CGPoint(x: 0, y: font.ascender)],
                                                  size: CGSize(width: width, height: lineHeight), lineHeight: lineHeight,
                                                  string: text, paletteIdentity: view.theme.identity, supported: true) else { return .list([]) }
            let generation = registry.register(id, layout.withFixedColors())
            return LoomHostText.spans(id: id, generation: generation, text: text)
        }
        view.handle("prepareCompletion", [.record([
            "scene": .record(completion.scene), "badgePath": .string(LoomSelectionShape.svg(completion.shape)),
            "headline": register("headline", completion.headline, line: completion.headlineLine, font: font),
            "subtitle": register("subtitle", completion.subtitle, line: completion.subtitleLine, font: subtitleFont)
        ])])
    }

    private var completionLayer: CALayer? {
        view.element(withId: "completion")?.renderObject as? CALayer
    }

    private func revealCompletion(animated: Bool) {
        if animated {
            view.updateNow()
            completionLayer?.speed = 0
            completionLayer?.timeOffset = 1
        }
        view.handle("revealCompletion", [animated ? .double(CACurrentMediaTime()) : .null])
        view.updateNow()
    }

    private func fillOutlines(_ line: CTLine, at point: CGPoint, in context: CGContext) {
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = attributes[kCTFontAttributeName as String] else {
                continue
            }
            let runFont = value as! CTFont
            for index in 0 ..< count {
                guard let path = CTFontCreatePathForGlyph(runFont, glyphs[index], nil) else {
                    continue
                }
                context.saveGState()
                context.translateBy(x: point.x + positions[index].x, y: point.y)
                context.scaleBy(x: 1, y: -1)
                context.addPath(path)
                context.fillPath()
                context.restoreGState()
            }
        }
    }

    public func renderGlyphs(in context: CGContext) {
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        if isRunning {
            for slot in slots where slot.present && slot.isLetter {
                context.textPosition = CGPoint(x: slot.x, y: slot.baseline)
                CTLineDraw(slot.glyph.line, context)
            }
            drawSubtitle(in: context)
            drawDots(in: context)
        }
        for item in drainBuffer {
            context.textPosition = CGPoint(x: item.position.x - item.glyph.width / 2, y: item.position.y + item.glyph.lift)
            CTLineDraw(item.glyph.line, context)
        }
        for arrival in arrivals {
            drawArrival(arrival, in: context)
        }
        for faller in fallers {
            drawTrail(faller, in: context)
            drawFaller(faller, in: context)
        }
        drawSparks(in: context)
        switch phase {
        case .running, .draining:
            punchHorizon(in: context, radius: horizon)
        case .collapsing:
            punchHorizon(in: context, radius: disk.unit * 2.6)
        case let .bang(start):
            drawBang(in: context, since: clock - start)
        case .finished:
            break
        }
    }

    private func drawSubtitle(in context: CGContext) {
        guard let first = subtitleSlots.first, let last = subtitleSlots.last else {
            return
        }
        let animating = cancelTicker != nil
        let span = last.x + last.glyph.width - first.x + shimmerWidth * 4
        let phase = clock.truncatingRemainder(dividingBy: shimmerPeriod) / shimmerPeriod
        let head = first.x - shimmerWidth * 2 + CGFloat(phase) * span
        let lineHeight = subtitleFont.ascender - subtitleFont.descender
        for slot in subtitleSlots where slot.isLetter {
            var alpha: CGFloat = 1
            if animating {
                let distance = (slot.x + slot.glyph.width / 2 - head) / shimmerWidth
                alpha = 0.55 + 0.45 * exp(-distance * distance)
            }
            let progress = animating ? CGFloat(min(1, (clock - slot.rolled) / rollDuration)) : 1
            context.saveGState()
            context.setAlpha(alpha)
            if progress < 1 {
                let ease = 1 - pow(1 - progress, 3)
                let travel = lineHeight * 0.75
                context.clip(to: CGRect(x: slot.x - 1, y: slot.baseline - subtitleFont.ascender - 1, width: slot.glyph.width + 2, height: lineHeight + 2))
                if let previous = slot.previous {
                    context.saveGState()
                    context.setAlpha(alpha * (1 - ease))
                    context.textPosition = CGPoint(x: slot.x, y: slot.baseline - travel * ease)
                    CTLineDraw(previous.line, context)
                    context.restoreGState()
                }
                context.setAlpha(alpha * ease)
                context.textPosition = CGPoint(x: slot.x, y: slot.baseline + travel * (1 - ease))
            } else {
                context.textPosition = CGPoint(x: slot.x, y: slot.baseline)
            }
            CTLineDraw(slot.glyph.line, context)
            context.restoreGState()
        }
    }

    private func punchHorizon(in context: CGContext, radius: CGFloat) {
        context.saveGState()
        context.setBlendMode(.clear)
        context.fillEllipse(in: CGRect(x: holeCenter.x - radius, y: holeCenter.y - radius, width: radius * 2, height: radius * 2))
        context.restoreGState()
    }

    private func drawBang(in context: CGContext, since: CFTimeInterval) {
        let palette = self.palette
        let reveal = CGFloat(max(0, min(1, (since - revealAt) / revealDuration)))
        for particle in particles {
            let alpha: CGFloat
            if particle.target != nil {
                alpha = 1 - reveal
            } else {
                let t = CGFloat(since / particle.life)
                alpha = max(0, 1 - t * t)
            }
            guard alpha > 0.01 else {
                continue
            }
            let speed = hypot(particle.velocity.dx, particle.velocity.dy)
            if particle.target == nil, speed > 40 {
                context.saveGState()
                context.setLineCap(.round)
                ChatBlackHoleEffect.streak(at: particle.position, velocity: particle.velocity, width: particle.size * 0.9, length: min(16, 2 + speed * 0.02), color: palette[particle.color % palette.count], alpha: alpha, in: context)
                context.restoreGState()
                continue
            }
            let stretch = min(1.8, 1 + speed / 260)
            context.saveGState()
            context.setFillColor(palette[particle.color % palette.count].withAlphaComponent(alpha).cgColor)
            context.translateBy(x: particle.position.x, y: particle.position.y)
            context.rotate(by: atan2(particle.velocity.dy, particle.velocity.dx))
            context.fillEllipse(in: CGRect(x: -particle.size * stretch, y: -particle.size, width: particle.size * stretch * 2, height: particle.size * 2))
            context.restoreGState()
        }
        if reveal > 0, let completion {
            context.saveGState()
            context.setAlpha(reveal * reveal * (3 - 2 * reveal))
            context.setBlendMode(.clear)
            strokeCheck(completion, in: context)
            context.restoreGState()
        }
    }

    private func drawDots(in context: CGContext) {
        guard dotted, let dot, let last = slots.last else {
            return
        }
        for index in 0 ..< dotCount {
            context.textPosition = CGPoint(x: last.x + last.glyph.width + CGFloat(index) * dot.width, y: last.baseline)
            CTLineDraw(dot.line, context)
        }
    }

    private func drawArrival(_ arrival: Arrival, in context: CGContext) {
        let slot = slots[arrival.slot]
        let target = slot.center
        let progress = min(1, CGFloat(arrival.age) / 0.3)
        let distance = hypot(arrival.position.x - target.x, arrival.position.y - target.y)
        let scale = 0.7 + 0.3 * progress
        context.saveGState()
        context.setAlpha(progress)
        context.translateBy(x: arrival.position.x, y: arrival.position.y)
        context.scaleBy(x: scale, y: scale)
        let blur = (1 - progress) * 4 + distance / 6
        if blur > 0.3 {
            context.setShadow(offset: .zero, blur: blur, color: color.withAlphaComponent(0.9).cgColor)
        }
        context.textPosition = CGPoint(x: -slot.glyph.width / 2, y: slot.glyph.lift)
        CTLineDraw(slot.glyph.line, context)
        context.restoreGState()
    }

    private func pose(_ faller: Faller) -> (stretch: CGFloat, shrink: CGFloat, alpha: CGFloat, heading: CGFloat) {
        let dx = holeCenter.x - faller.position.x
        let dy = holeCenter.y - faller.position.y
        let r = hypot(dx, dy)
        if faller.age < windup {
            let t = CGFloat(faller.age / windup)
            return (1 + 0.15 * t * t, 1, 1, atan2(dy, dx))
        }
        let speed = hypot(faller.velocity.dx, faller.velocity.dy)
        let heading = speed > 1 ? atan2(faller.velocity.dy, faller.velocity.dx) : atan2(dy, dx)
        let tidal = min(2.2, pow(reach * 0.7 / max(r, 1), 2) * 1.1)
        let stretch = 1 + min(0.5, speed / 1400) + tidal
        let near = max(0, min(1, (r - horizon) / (reach * 1.6 - horizon)))
        let shrink = 0.22 + 0.78 * near
        let redshift = sqrt(max(0, 1 - horizon / max(r, horizon)))
        return (stretch, shrink, min(1, redshift * 1.25), heading)
    }

    private func drawTrail(_ faller: Faller, in context: CGContext) {
        guard faller.trail.count > 2, faller.spiral != nil else {
            return
        }
        let thickness = font.xHeight * 0.38
        context.saveGState()
        context.setLineCap(.round)
        for index in 1 ..< faller.trail.count {
            let t = CGFloat(index) / CGFloat(faller.trail.count)
            let a = faller.trail[index - 1]
            let b = faller.trail[index]
            let r = hypot(b.x - holeCenter.x, b.y - holeCenter.y)
            let redshift = sqrt(max(0, 1 - horizon / max(r, horizon)))
            context.setStrokeColor(color.withAlphaComponent(color.alphaComponent * 0.45 * t * t * redshift).cgColor)
            context.setLineWidth(max(0.4, thickness * t))
            context.move(to: a)
            context.addLine(to: b)
            context.strokePath()
        }
        context.restoreGState()
    }

    private func drawFaller(_ faller: Faller, in context: CGContext) {
        let pose = pose(faller)
        context.saveGState()
        context.setAlpha(pose.alpha)
        context.translateBy(x: faller.position.x, y: faller.position.y)
        context.rotate(by: pose.heading)
        context.scaleBy(x: pose.stretch * pose.shrink, y: pose.shrink / sqrt(pose.stretch))
        context.rotate(by: -pose.heading)
        context.textPosition = CGPoint(x: -faller.glyph.width / 2, y: faller.glyph.lift)
        CTLineDraw(faller.glyph.line, context)
        context.restoreGState()
    }
}

private final class ChatBlackHoleWindowObserver: LoomViewPlugin {
    var changed: ((NSWindow?) -> Void)?

    func windowChanged(_ view: LoomView) { changed?(view.window) }
    func detach(_ view: LoomView) { changed?(nil) }
    func didRender(_ view: LoomView) {}
    func transform(for element: Element) -> CATransform3D? { nil }
    func mouseDown(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool { false }
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
}

private final class ChatBlackHoleGlyphSurface: CALayer, LoomHostedLayer {
    var layer: CALayer { self }
    weak var effect: ChatBlackHoleEffect?

    private var size: CGSize = .zero
    private var pending = false

    override init() {
        super.init()
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { nil }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size != self.size || scale != contentsScale else { return }
        self.size = size
        contentsScale = scale
        invalidate()
    }

    func invalidate() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pending else { return }
            self.drawFrame()
        }
    }

    func drawFrame() {
        pending = false
        guard superlayer != nil, !bounds.isEmpty else { return }
        setNeedsDisplay()
        displayIfNeeded()
    }

    override func draw(in context: CGContext) {
        effect?.renderGlyphs(in: context)
    }
}

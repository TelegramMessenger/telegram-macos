import Cocoa
import QuartzCore

final class ChatBlackHoleView: NSView {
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

    static let windup: CFTimeInterval = 0.14
    static let gravity: CGFloat = 5.9e6
    static let bow: CGFloat = 64
    static let diskReach: CGFloat = 7
    static let diskExtent: CGFloat = 24
    static let orbit: CGFloat = 330
    static let inflow: CGFloat = 17
    static let braking: CGFloat = 170
    static let spinDirection: CGFloat = -1
    static let substep: CFTimeInterval = 1.0 / 960.0
    static let captureInterval: CFTimeInterval = 0.13
    static let drainInterval: CFTimeInterval = 0.03
    static let cyclePause: CFTimeInterval = 0.7
    static let rebuildDelay: CFTimeInterval = 0.4
    static let arrivalStiffness: CGFloat = 300
    static let arrivalDamping: CGFloat = 24
    static let trailLength = 10
    static let dotsInterval: CFTimeInterval = 0.42
    static let collapseDuration: CFTimeInterval = 0.32
    static let formDelay: CFTimeInterval = 0.16
    static let revealAt: CFTimeInterval = 0.9
    static let revealDuration: CFTimeInterval = 0.35
    static let particleCount = 900
    static let targetCount = 620
    static let shimmerPeriod: CFTimeInterval = 1.8
    static let shimmerWidth: CGFloat = 26
    static let rollDuration: CFTimeInterval = 0.32
    static let pointerGravity: CGFloat = 1.2e6
    static let pointerSoftening: CGFloat = 10
    static let pointerNear: CGFloat = 70
    static let pointerReach: CGFloat = 140
    static let pointerExposure: CGFloat = 0.7
    static let pointerDustGain: CGFloat = 0.35

    let disk = ChatBlackHoleDiskView(frame: .zero)
    private let glyphs = ChatBlackHoleGlyphsView(frame: .zero)

    var holeCenter: CGPoint = .zero {
        didSet { needsLayout = true }
    }
    var unit: CGFloat = 2.5 {
        didSet {
            disk.unit = unit
            needsLayout = true
        }
    }
    var badgeRadius: CGFloat = 10
    var textOrigin: CGPoint = .zero {
        didSet {
            if oldValue != textOrigin {
                rebuild()
            }
        }
    }
    var subtitleOrigin: CGPoint = .zero {
        didSet {
            if oldValue != subtitleOrigin {
                rebuild()
            }
        }
    }
    var textWidth: CGFloat = 0 {
        didSet {
            if oldValue != textWidth {
                rebuild()
            }
        }
    }
    var particleColors: [NSColor] = []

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
    private var shake = CGPoint.zero
    private var finalLines: (headline: CTLine, subtitle: CTLine)?
    private var phase: Phase = .running
    private var feed: CGFloat = 0
    private var ticker: ChatDictationRevealTicker?
    private var last = CACurrentMediaTime()
    private var clock: CFTimeInterval = 0
    private var nextCapture: CFTimeInterval = 0.3
    private var cursor = -1
    private var seed: UInt64 = 0x9E3779B97F4A7C15
    var pointer: CGPoint?
    private(set) var running = false
    var onFinished: (() -> Void)?
    var onBang: (() -> Void)?

    override var isFlipped: Bool {
        return true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(disk)
        addSubview(glyphs)
        glyphs.owner = self
        glyphs.layerContentsPlacement = .center
        disk.unit = unit
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        ticker?.invalidate()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    override func layout() {
        super.layout()
        layoutDisk()
        let resized = glyphs.frame.size != bounds.size
        glyphs.frame = bounds
        glyphs.bounds = bounds
        if resized {
            glyphs.needsDisplay = true
        }
    }

    private var horizon: CGFloat {
        return unit * 2.6
    }

    private var reach: CGFloat {
        return unit * ChatBlackHoleView.diskReach
    }

    private var reduceMotion: Bool {
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    var isRunning: Bool {
        if case .running = phase {
            return true
        }
        return false
    }

    func update(text: String, subtitle: String, font: NSFont, subtitleFont: NSFont, color: NSColor, subtitleColor: NSColor) {
        guard isRunning else {
            return
        }
        var text = text
        dotted = false
        for suffix in ["…", "..."] where text.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count))
            dotted = true
            break
        }
        let changed = text != self.text || font != self.font || color != self.color
        let restyled = subtitleFont != self.subtitleFont || subtitleColor != self.subtitleColor
        let subtitleChanged = subtitle != self.subtitle
        self.text = text
        self.subtitle = subtitle
        self.font = font
        self.subtitleFont = subtitleFont
        self.color = color
        self.subtitleColor = subtitleColor
        if changed || restyled {
            rebuild()
        } else if subtitleChanged {
            let previous = subtitleSlots
            subtitleSlots = layoutSlots(subtitle, font: subtitleFont, color: subtitleColor, origin: subtitleOrigin)
            roll(from: previous)
        }
        glyphs.needsDisplay = true
    }

    private func roll(from previous: [Slot]) {
        let animate = ticker != nil
        let offset = subtitleSlots.count - previous.count
        for index in subtitleSlots.indices {
            let old = index - offset
            guard old >= 0, old < previous.count else {
                if animate {
                    subtitleSlots[index].rolled = clock
                }
                continue
            }
            let before = previous[old].glyph.character
            let after = subtitleSlots[index].glyph.character
            if before != after, animate {
                subtitleSlots[index].previous = previous[old].glyph
                subtitleSlots[index].rolled = clock
            }
        }
    }

    func setRunning(_ running: Bool, animated: Bool = true) {
        self.running = running
        if running {
            startTicker(animated: animated)
        } else if isRunning {
            stopTicker()
            reset()
        }
        disk.render()
        glyphs.needsDisplay = true
    }

    private func startTicker(animated: Bool) {
        guard ticker == nil, animated, !reduceMotion else {
            return
        }
        last = CACurrentMediaTime()
        ticker = ChatDictationRevealTicker(view: self, tick: { [weak self] in
            self?.advance()
        })
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    func finish(headline: String, subtitle: String, font: NSFont, subtitleFont: NSFont, color: NSColor, subtitleColor: NSColor) {
        guard isRunning else {
            return
        }
        finalLines = (CTLineCreateWithAttributedString(NSAttributedString(string: headline, attributes: [.font: font, .foregroundColor: color])), CTLineCreateWithAttributedString(NSAttributedString(string: subtitle, attributes: [.font: subtitleFont, .foregroundColor: subtitleColor])))
        rebuilds.removeAll()
        for arrival in arrivals {
            slots[arrival.slot].present = true
        }
        arrivals.removeAll()
        var items: [(glyph: Glyph, position: CGPoint)] = []
        for slot in slots + subtitleSlots where slot.present && slot.isLetter {
            items.append((slot.glyph, CGPoint(x: slot.x + slot.glyph.width / 2, y: slot.baseline - slot.glyph.lift)))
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
        for index in slots.indices {
            slots[index].present = false
        }
        for index in subtitleSlots.indices {
            subtitleSlots[index].present = false
        }
        dotted = false
        phase = .draining
        nextCapture = clock
        if running, window != nil {
            startTicker(animated: true)
        }
        if ticker == nil {
            drainBuffer.removeAll()
            phase = .finished
            disk.alphaValue = 0
            onFinished?()
        }
        glyphs.needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopTicker()
        } else if running, !isFinished {
            startTicker(animated: true)
        }
    }

    var longestFlight: CFTimeInterval {
        return fallers.map(\.age).max() ?? 0
    }

    var isFinished: Bool {
        if case .finished = phase {
            return true
        }
        return false
    }

    private var dotCount: Int {
        return ticker != nil ? Int(clock / ChatBlackHoleView.dotsInterval) % 3 + 1 : 3
    }

    private func reset() {
        fallers.removeAll()
        arrivals.removeAll()
        rebuilds.removeAll()
        particles.removeAll()
        sparks.removeAll()
        drainBuffer.removeAll()
        for index in slots.indices {
            slots[index].present = true
        }
        for index in subtitleSlots.indices {
            subtitleSlots[index].present = true
        }
        cursor = -1
    }

    func restart() {
        stopTicker()
        phase = .running
        finalLines = nil
        feed = 0
        disk.unit = unit
        disk.alphaValue = 1
        dotted = true
        rebuild()
        clock = 0
        nextCapture = 0.3
        if running {
            startTicker(animated: true)
        }
    }

    private func glyph(_ string: String, font: NSFont, color: NSColor) -> Glyph {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color]))
        return Glyph(character: string, line: line, width: CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)), lift: font.xHeight / 2)
    }

    private func layoutSlots(_ text: String, font: NSFont, color: NSColor, origin: CGPoint) -> [Slot] {
        let full = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        var result: [Slot] = []
        var offset = text.startIndex
        let limit = textWidth > 0 ? textWidth : .greatestFiniteMagnitude
        let baseline = origin.y + font.ascender
        for character in text {
            let next = text.index(after: offset)
            let lower = text.utf16.distance(from: text.startIndex, to: offset)
            let upper = text.utf16.distance(from: text.startIndex, to: next)
            let x = CTLineGetOffsetForStringIndex(full, lower, nil)
            let end = CTLineGetOffsetForStringIndex(full, upper, nil)
            if end > limit {
                break
            }
            let item = glyph(String(character), font: font, color: color)
            result.append(Slot(glyph: Glyph(character: item.character, line: item.line, width: max(0, end - x), lift: item.lift), x: origin.x + x, baseline: baseline, isLetter: !character.isWhitespace))
            offset = next
        }
        return result
    }

    private func rebuild() {
        slots = layoutSlots(text, font: font, color: color, origin: textOrigin)
        subtitleSlots = layoutSlots(subtitle, font: subtitleFont, color: subtitleColor, origin: subtitleOrigin)
        dot = glyph(".", font: font, color: color)
        if isRunning {
            reset()
        } else {
            for index in slots.indices {
                slots[index].present = false
            }
            for index in subtitleSlots.indices {
                subtitleSlots[index].present = false
            }
        }
        glyphs.needsDisplay = true
    }

    private func home(_ slot: Int) -> CGPoint {
        let item = slots[slot]
        return CGPoint(x: item.x + item.glyph.width / 2, y: item.baseline - item.glyph.lift)
    }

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
        glyphs.needsDisplay = true
        if case .finished = phase {
            stopTicker()
            onFinished?()
        }
    }

    private func trackPointer() -> CGPoint? {
        guard let window, window.isVisible, let content = window.contentView else {
            return nil
        }
        let location = window.mouseLocationOutsideOfEventStream
        guard content.bounds.contains(content.convert(location, from: nil)) else {
            return nil
        }
        return convert(location, from: nil)
    }

    static func pointerPull(at position: CGPoint, pointer: CGPoint?) -> CGVector {
        guard let pointer else {
            return CGVector(dx: 0, dy: 0)
        }
        let dx = pointer.x - position.x
        let dy = pointer.y - position.y
        let squared = dx * dx + dy * dy
        let reach = ChatBlackHoleView.pointerReach
        guard squared < reach * reach else {
            return CGVector(dx: 0, dy: 0)
        }
        let soft = ChatBlackHoleView.pointerSoftening
        let near = ChatBlackHoleView.pointerNear
        let t = max(0, min(1, (sqrt(squared) - near) / (reach - near)))
        let taper = 1 - t * t * (3 - 2 * t)
        let strength = ChatBlackHoleView.pointerGravity / pow(squared + soft * soft, 1.5) * taper
        return CGVector(dx: dx * strength, dy: dy * strength)
    }

    static func pointerCloseness(at position: CGPoint, pointer: CGPoint?) -> CGFloat {
        guard let pointer else {
            return 0
        }
        let distance = hypot(pointer.x - position.x, pointer.y - position.y) / (ChatBlackHoleView.pointerSoftening * 2.5)
        return 1 / (1 + distance * distance)
    }

    func simulate(_ dt: CFTimeInterval) {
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
                nextCapture = clock + ChatBlackHoleView.drainInterval
            }
            if drainBuffer.isEmpty, fallers.isEmpty {
                phase = .collapsing(clock)
            }
        case let .collapsing(start):
            let t = min(1, (clock - start) / ChatBlackHoleView.collapseDuration)
            let ease = CGFloat(t * t * t)
            disk.unit = unit * (1 - 0.82 * ease)
            feed = 1.2 + 2.5 * ease
            if t >= 1 {
                bang()
            }
        case let .bang(start):
            stepParticles(CGFloat(dt), since: clock - start)
            if clock - start > ChatBlackHoleView.revealAt + ChatBlackHoleView.revealDuration + 0.05, !particles.contains(where: { $0.target == nil }) {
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
            let step = min(ChatBlackHoleView.substep, remaining)
            remaining -= step
            stepFallers(CGFloat(step))
            stepArrivals(CGFloat(step))
        }
        for index in fallers.indices {
            fallers[index].trail.append(fallers[index].position)
            if fallers[index].trail.count > ChatBlackHoleView.trailLength {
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
            return 1 + CGFloat(min(1, (clock - start) / ChatBlackHoleView.collapseDuration))
        default:
            return 0
        }
    }

    private func emit(_ dt: CFTimeInterval) {
        let level = instability
        guard level > 0 else {
            shake = .zero
            if !sparks.isEmpty || disk.frame.origin != diskOrigin {
                needsLayout = true
            }
            return
        }
        feed = max(feed, min(1.4, level * 0.9))
        let rate = 10 + 240 * pow(min(1, level), 2) + 420 * max(0, level - 1)
        emitDebt += rate * CGFloat(dt)
        let colors = max(1, particleColors.count)
        let edge = (disk.unit) * 2.6
        while emitDebt >= 1 {
            emitDebt -= 1
            let angle = random() * 2 * .pi
            let speed = (50 + random() * 120) * (0.8 + min(1, level) * 0.9)
            let swirl = ChatBlackHoleView.spinDirection * speed * 0.6
            let ux = cos(angle)
            let uy = sin(angle)
            let start = CGPoint(x: holeCenter.x + ux * edge * 1.15, y: holeCenter.y + uy * edge * 1.15)
            sparks.append(Spark(position: start, velocity: CGVector(dx: ux * speed - uy * swirl, dy: (uy * speed + ux * swirl) * 0.45), life: 0.22 + Double(random()) * 0.3, size: 0.35 + random() * 0.4, color: Int(random() * CGFloat(colors)) % colors))
        }
        let amplitude = max(0, level - 0.55) * 0.45
        shake = CGPoint(x: amplitude * CGFloat(sin(clock * 71) + 0.6 * sin(clock * 113 + 1.3)), y: amplitude * CGFloat(cos(clock * 83) + 0.6 * sin(clock * 127 + 0.4)))
        layoutDisk()
    }

    private var diskOrigin: CGPoint {
        let size = unit * ChatBlackHoleView.diskExtent * 2
        return CGPoint(x: holeCenter.x - size / 2, y: holeCenter.y - size / 2)
    }

    private func layoutDisk() {
        let size = unit * ChatBlackHoleView.diskExtent * 2
        disk.frame = NSRect(x: diskOrigin.x + shake.x, y: diskOrigin.y + shake.y, width: size, height: size)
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
            let nudge = ChatBlackHoleView.pointerPull(at: sparks[index].position, pointer: pointer)
            sparks[index].velocity.dx = sparks[index].velocity.dx * drag + nudge.dx * ChatBlackHoleView.pointerDustGain * dt
            sparks[index].velocity.dy = sparks[index].velocity.dy * drag + nudge.dy * ChatBlackHoleView.pointerDustGain * dt
            sparks[index].position.x += sparks[index].velocity.dx * dt
            sparks[index].position.y += sparks[index].velocity.dy * dt
            index += 1
        }
    }

    private func drawSparks(in context: CGContext) {
        let palette = particleColors.isEmpty ? [color] : particleColors
        context.saveGState()
        context.setLineCap(.round)
        for spark in sparks {
            let t = CGFloat(spark.age / spark.life)
            let alpha = (1 - t) * min(1, t * 6)
            guard alpha > 0.01 else {
                continue
            }
            ChatBlackHoleView.streak(at: spark.position, velocity: spark.velocity, width: spark.size, length: min(9, 1.5 + hypot(spark.velocity.dx, spark.velocity.dy) * 0.03), color: palette[spark.color % palette.count], alpha: alpha, in: context)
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
            return ChatBlackHoleView.cyclePause
        }
        cursor = slot
        slots[slot].present = false
        launch(slots[slot].glyph, at: home(slot))
        rebuilds.append((slot, clock + ChatBlackHoleView.rebuildDelay + Double(random()) * 0.15))
        let next = slots.indices.first(where: { $0 > slot && slots[$0].isLetter })
        let gap = next.map { slots[$0].x - slots[slot].x } ?? 0
        return ChatBlackHoleView.captureInterval * Double(max(0.6, min(1.6, gap / 8)))
    }

    private func launch(_ glyph: Glyph, at position: CGPoint) {
        fallers.append(Faller(glyph: glyph, position: position))
    }

    private func spawnArrival(_ slot: Int) {
        let target = home(slot)
        let angle = -CGFloat.pi / 2 + (random() - 0.5) * 1.6
        let distance = 7 + random() * 6
        arrivals.append(Arrival(slot: slot, position: CGPoint(x: target.x + cos(angle) * distance, y: target.y + sin(angle) * distance)))
    }

    private func release(_ faller: inout Faller) {
        let dx = faller.position.x - holeCenter.x
        let dy = faller.position.y - holeCenter.y
        let r = max(1, hypot(dx, dy))
        let periapsis = max(0.3, min(6, ChatBlackHoleView.bow / r)) * (0.8 + random() * 0.4)
        let speed = sqrt(2 * ChatBlackHoleView.gravity * periapsis / (r * (r + periapsis)))
        let tx = -dy / r * ChatBlackHoleView.spinDirection
        let ty = dx / r * ChatBlackHoleView.spinDirection
        faller.velocity = CGVector(dx: tx * speed, dy: ty * speed)
    }

    private func stepFallers(_ dt: CGFloat) {
        var index = 0
        while index < fallers.count {
            var faller = fallers[index]
            let wasWinding = faller.age < ChatBlackHoleView.windup
            faller.age += CFTimeInterval(dt)
            if faller.age < ChatBlackHoleView.windup {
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
                faller.spiral = (r, atan2(uy, ux), radial, tangential + ChatBlackHoleView.spinDirection * abs(radial) * 0.6)
            }
            if var spiral = faller.spiral {
                let dilation = pow(max(0.05, 1 - horizon / spiral.radius), 0.6)
                let local = dt * dilation
                let orbit = ChatBlackHoleView.spinDirection * ChatBlackHoleView.orbit * pow(reach / spiral.radius, 0.5)
                let inflow = -ChatBlackHoleView.inflow * pow(reach / spiral.radius, 1.2)
                let rate = min(1, ChatBlackHoleView.braking * local)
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
                let pull = ChatBlackHoleView.gravity / (r * r)
                let nudge = ChatBlackHoleView.pointerPull(at: faller.position, pointer: pointer)
                let grip = CGFloat(exp(-Double(faller.exposure / ChatBlackHoleView.pointerExposure)))
                faller.exposure += ChatBlackHoleView.pointerCloseness(at: faller.position, pointer: pointer) * dt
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
            let target = home(arrival.slot)
            let ax = -ChatBlackHoleView.arrivalStiffness * (arrival.position.x - target.x) - ChatBlackHoleView.arrivalDamping * arrival.velocity.dx
            let ay = -ChatBlackHoleView.arrivalStiffness * (arrival.position.y - target.y) - ChatBlackHoleView.arrivalDamping * arrival.velocity.dy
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
        guard finalLines != nil else {
            return []
        }
        let scale: CGFloat = 2
        let width = Int(bounds.width * scale)
        let height = Int(bounds.height * scale)
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            return []
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        drawFinal(in: context, alpha: 1, mask: true)
        guard let data = context.data else {
            return []
        }
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height)
        var points: [CGPoint] = []
        for y in 0 ..< height {
            for x in 0 ..< width where pixels[y * width + x] > 140 {
                points.append(CGPoint(x: (CGFloat(x) + 0.5) / scale, y: (CGFloat(y) + 0.5) / scale))
            }
        }
        guard !points.isEmpty else {
            return []
        }
        return (0 ..< min(ChatBlackHoleView.targetCount, points.count)).map { _ in
            points[Int(random() * CGFloat(points.count)) % points.count]
        }
    }

    private func bang() {
        phase = .bang(clock)
        feed = 0
        disk.unit = unit
        disk.alphaValue = 0
        let targets = finalTargets()
        particles.removeAll()
        let colors = max(1, particleColors.count)
        for index in 0 ..< ChatBlackHoleView.particleCount {
            let angle = random() * 2 * .pi
            let target = index < targets.count ? targets[index] : nil
            let speed = (140 + pow(random(), 1.6) * 1100) * (target == nil ? 1 : 0.75)
            let squash: CGFloat = target == nil ? 0.42 : 0.55
            let backward: CGFloat = cos(angle) < 0 ? 0.3 : 1
            let delay = ChatBlackHoleView.formDelay + Double(target.map { hypot($0.x - holeCenter.x, $0.y - holeCenter.y) } ?? 0) / 1100 + Double(random()) * 0.05
            particles.append(Particle(position: holeCenter, velocity: CGVector(dx: cos(angle) * speed * backward, dy: sin(angle) * speed * squash), target: target, size: target == nil ? 0.5 + random() * 1.1 : 0.55 + random() * 0.45, color: Int(random() * CGFloat(colors)) % colors, life: 0.5 + Double(random()) * 0.75, delay: delay))
        }
        onBang?()
    }

    private func stepParticles(_ dt: CGFloat, since: CFTimeInterval) {
        var index = 0
        while index < particles.count {
            var particle = particles[index]
            let speed = hypot(particle.velocity.dx, particle.velocity.dy)
            let drag = exp(-(2.4 + speed * 0.011) * dt)
            let nudge = ChatBlackHoleView.pointerPull(at: particle.position, pointer: pointer)
            particle.velocity.dx = particle.velocity.dx * drag + nudge.dx * ChatBlackHoleView.pointerDustGain * dt
            particle.velocity.dy = particle.velocity.dy * drag + nudge.dy * ChatBlackHoleView.pointerDustGain * dt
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

    private func drawFinal(in context: CGContext, alpha: CGFloat, mask: Bool) {
        guard let finalLines else {
            return
        }
        context.saveGState()
        context.setAlpha(alpha)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.setFillColor(mask ? NSColor.white.cgColor : color.cgColor)
        context.fillEllipse(in: CGRect(x: holeCenter.x - badgeRadius, y: holeCenter.y - badgeRadius, width: badgeRadius * 2, height: badgeRadius * 2))
        context.saveGState()
        if mask {
            context.setStrokeColor(NSColor.black.cgColor)
        } else {
            context.setBlendMode(.clear)
        }
        context.setLineWidth(badgeRadius * 0.2)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.move(to: CGPoint(x: holeCenter.x - badgeRadius * 0.42, y: holeCenter.y + badgeRadius * 0.02))
        context.addLine(to: CGPoint(x: holeCenter.x - badgeRadius * 0.1, y: holeCenter.y + badgeRadius * 0.34))
        context.addLine(to: CGPoint(x: holeCenter.x + badgeRadius * 0.44, y: holeCenter.y - badgeRadius * 0.3))
        context.strokePath()
        context.restoreGState()
        let headlinePoint = CGPoint(x: textOrigin.x, y: textOrigin.y + font.ascender)
        let subtitlePoint = CGPoint(x: subtitleOrigin.x, y: subtitleOrigin.y + subtitleFont.ascender)
        if mask {
            context.setFillColor(NSColor.white.cgColor)
            fillOutlines(finalLines.headline, at: headlinePoint, in: context)
            fillOutlines(finalLines.subtitle, at: subtitlePoint, in: context)
        } else {
            context.textPosition = headlinePoint
            CTLineDraw(finalLines.headline, context)
            context.textPosition = subtitlePoint
            CTLineDraw(finalLines.subtitle, context)
        }
        context.restoreGState()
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

    func renderGlyphs(in context: CGContext) {
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for slot in slots where slot.present && slot.isLetter {
            context.textPosition = CGPoint(x: slot.x, y: slot.baseline)
            CTLineDraw(slot.glyph.line, context)
        }
        drawSubtitle(in: context)
        drawDots(in: context)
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
            drawFinal(in: context, alpha: 1, mask: false)
        }
    }

    private func drawSubtitle(in context: CGContext) {
        guard let first = subtitleSlots.first, let last = subtitleSlots.last else {
            return
        }
        let animating = ticker != nil
        let span = last.x + last.glyph.width - first.x + ChatBlackHoleView.shimmerWidth * 4
        let phase = clock.truncatingRemainder(dividingBy: ChatBlackHoleView.shimmerPeriod) / ChatBlackHoleView.shimmerPeriod
        let head = first.x - ChatBlackHoleView.shimmerWidth * 2 + CGFloat(phase) * span
        let lineHeight = subtitleFont.ascender - subtitleFont.descender
        for slot in subtitleSlots where slot.present && slot.isLetter {
            var alpha: CGFloat = 1
            if animating {
                let distance = (slot.x + slot.glyph.width / 2 - head) / ChatBlackHoleView.shimmerWidth
                alpha = 0.55 + 0.45 * exp(-distance * distance)
            }
            let progress = animating ? CGFloat(min(1, (clock - slot.rolled) / ChatBlackHoleView.rollDuration)) : 1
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
        let flash = CGFloat(exp(-since / 0.09))
        if flash > 0.01 {
            let glow = particleColors.first ?? color
            let colors = [glow.withAlphaComponent(flash).cgColor, glow.withAlphaComponent(flash * 0.35).cgColor, glow.withAlphaComponent(0).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: nil, colors: colors, locations: [0, 0.3, 1]) {
                context.saveGState()
                context.translateBy(x: holeCenter.x, y: holeCenter.y)
                context.scaleBy(x: 1, y: 0.62)
                context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 16 + CGFloat(pow(since / 0.3, 0.4)) * 60, options: [])
                context.restoreGState()
            }
        }
        let wave = CGFloat(since / 0.7)
        if wave < 1 {
            let radius = 4 + 150 * pow(wave, 0.4)
            let fade = pow(1 - wave, 1.6)
            context.saveGState()
            context.setStrokeColor((particleColors.first ?? color).withAlphaComponent(0.6 * fade).cgColor)
            context.setLineWidth(0.6 + 2.6 * fade)
            context.strokeEllipse(in: CGRect(x: holeCenter.x - radius, y: holeCenter.y - radius * 0.4, width: radius * 2, height: radius * 0.8))
            context.restoreGState()
        }
        let reveal = CGFloat(max(0, min(1, (since - ChatBlackHoleView.revealAt) / ChatBlackHoleView.revealDuration)))
        let palette = particleColors.isEmpty ? [color] : particleColors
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
                ChatBlackHoleView.streak(at: particle.position, velocity: particle.velocity, width: particle.size * 0.9, length: min(16, 2 + speed * 0.02), color: palette[particle.color % palette.count], alpha: alpha, in: context)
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
        if reveal > 0 {
            drawFinal(in: context, alpha: reveal * reveal * (3 - 2 * reveal), mask: false)
        }
    }

    private func drawDots(in context: CGContext) {
        guard dotted, let dot, let last = slots.last, isRunning else {
            return
        }
        for index in 0 ..< dotCount {
            context.textPosition = CGPoint(x: last.x + last.glyph.width + CGFloat(index) * dot.width, y: last.baseline)
            CTLineDraw(dot.line, context)
        }
    }

    private func drawArrival(_ arrival: Arrival, in context: CGContext) {
        let slot = slots[arrival.slot]
        let target = home(arrival.slot)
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
        if faller.age < ChatBlackHoleView.windup {
            let t = CGFloat(faller.age / ChatBlackHoleView.windup)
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

final class ChatBlackHoleGlyphsView: NSView {
    weak var owner: ChatBlackHoleView?

    override var isFlipped: Bool {
        return true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else {
            return
        }
        owner?.renderGlyphs(in: context)
    }
}

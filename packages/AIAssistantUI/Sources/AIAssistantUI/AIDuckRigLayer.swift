import AppKit
import QuartzCore
import simd

final class AIDuckRigLayer: CALayer {
    static var reducesMotion: () -> Bool = { false }
    static let reach = CGSize(width: 6, height: 4)
    static let omega: CGFloat = 40
    static let canvas: CGFloat = 256
    static let fps: Double = 60

    private(set) var duckStyle: AIDuckStyle = .blue
    private(set) var mirrored = false
    private(set) var duckPose: AIDuckPose = .rest
    private(set) var hasContent = false
    private(set) var dimmed = false
    private(set) var shownPosition: AIDuckPosition?
    var idleMorphInterval: TimeInterval = 0
    var cursor: (() -> CGVector?)?
    var displayRate: Double = 60

    private var program = AIDuckProgram(runs: [], loop: [])
    private var runIndex = 0
    private var progress: Double = 0
    private var holding = false
    private var sample: Double = 0
    private var link: Timer?
    private var lastTick: CFTimeInterval = 0
    private var idleTimer: Timer?
    private var eyes = (x: CGFloat(0), y: CGFloat(0), vx: CGFloat(0), vy: CGFloat(0))
    private var following = false
    private var lastCursor: CGVector?
    private var lastMove: CFTimeInterval = -10
    private var blinkTimer: Timer?
    private var blinkStart: CFTimeInterval?
    private var blinkCount = 0
    private var words: [(start: CFTimeInterval, shape: Int)] = []
    private var happyUntil: CFTimeInterval = 0
    private var dim: Float = 0
    private var dimTarget: Float = 0
    private var drawn = false
    private var dirty = true
    private var pixelSize = (width: 0, height: 0)
    private var beak: SIMD2<Float>?
    private var remoteClient: AIDuckRemote?
    private var remoteGeneration = -1
    var displayColorSpace: CGColorSpace? {
        didSet {
            guard !AIDuckRigLayer.sameSpace(displayColorSpace, oldValue) else {
                return
            }
            dirty = true
            wake()
        }
    }

    static let wordOpen: CFTimeInterval = 0.04
    static let wordHold: CFTimeInterval = 0.03
    static let wordClose: CFTimeInterval = 0.08
    static let wordSpacing: CFTimeInterval = 0.16
    static let wordsPerBatch = 6

    var isPaused = false {
        didSet {
            guard isPaused != oldValue else {
                return
            }
            if isPaused {
                idleTimer?.invalidate()
                idleTimer = nil
                blinkTimer?.invalidate()
                blinkTimer = nil
                stopLink()
                remoteClient?.cancelPending()
            } else {
                if holding {
                    scheduleIdle()
                    scheduleBlink()
                }
                wake()
            }
        }
    }

    override init() {
        super.init()
        isOpaque = false
        needsDisplayOnBoundsChange = false
        actions = ["contents": NSNull()]
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        idleTimer?.invalidate()
        blinkTimer?.invalidate()
        link?.invalidate()
        remoteClient?.close()
    }

    static func sameSpace(_ lhs: CGColorSpace?, _ rhs: CGColorSpace?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return true
        case let (left?, right?):
            return left === right || CFEqual(left, right)
        default:
            return false
        }
    }

    private var remote: AIDuckRemote {
        if let remoteClient, remoteGeneration == AIDuckRigStore.shared.generation {
            return remoteClient
        }
        remoteClient?.close()
        let client = AIDuckRemote()
        client.onFrame = { [weak self] frame in
            self?.show(frame)
        }
        client.onEvent = { event in
            AIDuckRigStore.shared.note(event)
        }
        remoteClient = client
        remoteGeneration = AIDuckRigStore.shared.generation
        return client
    }

    private func show(_ frame: AIDuckRemoteFrame) {
        guard let image = frame.image else {
            return
        }
        beak = frame.beak
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contents = image
        CATransaction.commit()
        drawn = true
    }

    override var bounds: CGRect {
        didSet {
            resize()
        }
    }

    override var contentsScale: CGFloat {
        didSet {
            resize()
        }
    }

    private func resize() {
        let width = Int((bounds.width * contentsScale).rounded())
        let height = Int((bounds.height * contentsScale).rounded())
        guard width > 0, height > 0, pixelSize != (width, height) else {
            return
        }
        pixelSize = (width, height)
        dirty = true
        wake()
    }

    var drawsNothing: Bool {
        return hasContent && !drawn
    }

    func ensureVisible() {
        guard hasContent, !isPaused, !drawn else {
            return
        }
        dirty = true
        wake()
    }

    func set(style: AIDuckStyle, pose: AIDuckPose, dimmed: Bool = false) {
        let styleChanged = style != duckStyle || !hasContent
        if dimmed != self.dimmed {
            self.dimmed = dimmed
            dimTarget = dimmed ? 1 : 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = presentation()?.opacity ?? opacity
            fade.toValue = dimmed ? 0.6 : 1
            fade.duration = 0.3
            opacity = dimmed ? 0.6 : 1
            add(fade, forKey: "duck.dim")
        }
        let previous = shownPosition
        duckStyle = style
        duckPose = pose
        hasContent = true
        holding = false
        idleTimer?.invalidate()
        idleTimer = nil
        blinkTimer?.invalidate()
        blinkTimer = nil
        following = false
        let from = styleChanged ? previous.flatMap { AIDuckRigLayer.carry($0, to: style) } : previous
        start(AIDuckPlanner.program(from: from, style: style, pose: pose), at: from ?? AIDuckPosition(clip: pose.key(style), index: 0))
    }

    static func carry(_ position: AIDuckPosition, to style: AIDuckStyle) -> AIDuckPosition? {
        guard let dash = position.clip.firstIndex(of: "-") else {
            return nil
        }
        return AIDuckPosition(clip: style.rawValue + position.clip[dash...], index: position.index)
    }

    private func start(_ next: AIDuckProgram, at position: AIDuckPosition?) {
        program = next
        runIndex = 0
        progress = 0
        if program.runs.isEmpty {
            program.runs = program.loop
        }
        dirty = true
        if program.runs.isEmpty, let position {
            shownPosition = position
            sample = Double(AIDuckClipLayout.of(position.clip).sample(position.index))
            hold()
        }
        wake()
    }

    func setMirrored(_ value: Bool, animated: Bool) {
        guard value != mirrored else {
            return
        }
        mirrored = value
        let target: CGFloat = value ? -1 : 1
        let current = (presentation()?.value(forKeyPath: "transform.scale.x") as? NSNumber).map { CGFloat($0.doubleValue) } ?? -target
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        transform = CATransform3DMakeScale(target, 1, 1)
        CATransaction.commit()
        removeAnimation(forKey: "duck.turn")
        guard animated, !AIDuckRigLayer.reducesMotion() else {
            return
        }
        let turn = CAKeyframeAnimation(keyPath: "transform.scale.x")
        turn.values = [current, 0, target * 1.06, target]
        turn.keyTimes = [0, 0.45, 0.8, 1]
        turn.timingFunctions = [CAMediaTimingFunction(name: .easeIn), CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        turn.duration = AIDuckFacing.turnDuration
        add(turn, forKey: "duck.turn")
    }

    private var eyesAllowed: Bool {
        return holding && duckPose == .rest && !dimmed && !isPaused && hasContent
    }

    var eyesCentered: Bool {
        return abs(eyes.x) < 0.05 && abs(eyes.y) < 0.05 && abs(eyes.vx) < 0.5 && abs(eyes.vy) < 0.5
    }

    func look(toward vector: CGVector?, moved: Bool) {
        let now = CACurrentMediaTime()
        if moved {
            lastMove = now
        }
        guard eyesAllowed else {
            following = false
            if !eyesCentered {
                wake()
            }
            return
        }
        if vector != nil, now - lastMove < 2, !AIDuckRigLayer.reducesMotion() {
            following = true
            wake()
        }
    }

    static func eyeOffset(toward vector: CGVector) -> CGVector {
        var x = CGFloat(tanh(Double(vector.dx / 160)))
        var y = CGFloat(tanh(Double(vector.dy / 140)))
        let length = (x * x + y * y).squareRoot()
        if length > 1 {
            x /= length
            y /= length
        }
        return CGVector(dx: x * reach.width, dy: y * reach.height)
    }

    func speak(words count: Int, every spacing: CFTimeInterval, after delay: CFTimeInterval = 0) {
        guard count > 0, hasContent, !isPaused, !AIDuckRigLayer.reducesMotion() else {
            return
        }
        let now = CACurrentMediaTime()
        let gap = max(spacing, AIDuckRigLayer.wordSpacing)
        words.removeAll { now - $0.start > AIDuckRigLayer.wordOpen + AIDuckRigLayer.wordHold + AIDuckRigLayer.wordClose }
        let first = max(now + delay, (words.last?.start ?? 0) + gap)
        for index in 0 ..< min(count, AIDuckRigLayer.wordsPerBatch) {
            words.append((first + Double(index) * gap, (words.count + index) % 3))
        }
        wake()
    }

    func smile(for duration: CFTimeInterval = 0.9) {
        guard hasContent, !isPaused, !AIDuckRigLayer.reducesMotion() else {
            return
        }
        happyUntil = CACurrentMediaTime() + duration
        wake()
    }

    func beakOffset() -> CGVector? {
        guard let anchor = beak else {
            return nil
        }
        return CGVector(dx: CGFloat(anchor.x) * (mirrored ? -1 : 1) * bounds.width / 2, dy: CGFloat(anchor.y) * bounds.height / 2)
    }

    private func wake() {
        guard link == nil, !isPaused, hasContent else {
            return
        }
        lastTick = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1 / min(max(displayRate, 60), 120), repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        link = timer
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = min(max(now - lastTick, 0), 0.1)
        lastTick = now
        var moving = advance(dt)
        moving = stepEyes(CGFloat(dt), now: now) || moving
        if dim != dimTarget {
            dim += (dimTarget - dim) * Float(min(1, dt * 10))
            if abs(dim - dimTarget) < 0.01 {
                dim = dimTarget
            }
            moving = true
        }
        if let blinkStart, now - blinkStart > 0.16 {
            self.blinkStart = nil
            dirty = true
        }
        let talking = !words.isEmpty || now < happyUntil + 0.2
        if talking {
            words.removeAll { now - $0.start > AIDuckRigLayer.wordOpen + AIDuckRigLayer.wordHold + AIDuckRigLayer.wordClose }
        }
        if moving || dirty || talking || blinkStart != nil {
            render(now: now)
            dirty = false
        } else {
            stopLink()
        }
    }

    private func advance(_ dt: Double) -> Bool {
        guard runIndex < program.runs.count else {
            return false
        }
        var run = program.runs[runIndex]
        progress += dt * AIDuckRigLayer.fps * run.rate
        while progress >= Double(run.range.count) {
            progress -= Double(run.range.count)
            runIndex += 1
            if runIndex >= program.runs.count {
                if !program.loop.isEmpty {
                    program.runs = program.loop
                    runIndex = 0
                } else {
                    runIndex = program.runs.count
                    progress = 0
                    shownPosition = AIDuckPosition(clip: run.clip, index: run.range.upperBound - 1)
                    sample = Double(AIDuckClipLayout.of(run.clip).sample(run.range.upperBound - 1))
                    hold()
                    return false
                }
            }
            run = program.runs[runIndex]
        }
        let layout = AIDuckClipLayout.of(run.clip)
        let index = run.range.lowerBound + Int(progress)
        let low = layout.sample(index)
        let high = index + 1 < run.range.upperBound ? layout.sample(index + 1) : low
        let t = progress - progress.rounded(.down)
        sample = abs(high - low) == 1 ? Double(low) + Double(high - low) * t : Double(low)
        shownPosition = AIDuckPosition(clip: run.clip, index: index)
        return true
    }

    private func hold() {
        holding = true
        dirty = true
        scheduleIdle()
        scheduleBlink()
    }

    private func stepEyes(_ dt: CGFloat, now: CFTimeInterval) -> Bool {
        guard following || !eyesCentered else {
            return false
        }
        var target = CGVector.zero
        if eyesAllowed, !AIDuckRigLayer.reducesMotion(), let vector = cursor?() {
            if let lastCursor, hypot(vector.dx - lastCursor.dx, vector.dy - lastCursor.dy) > 0.5 {
                lastMove = now
            }
            lastCursor = vector
            if now - lastMove < 2 {
                target = AIDuckRigLayer.eyeOffset(toward: mirrored ? CGVector(dx: -vector.dx, dy: vector.dy) : vector)
            }
        }
        let steps = max(1, Int((dt * 240).rounded(.up)))
        let h = dt / CGFloat(steps)
        let omega = AIDuckRigLayer.omega
        for _ in 0 ..< steps {
            eyes.vx += (-omega * omega * (eyes.x - target.dx) - 2 * omega * eyes.vx) * h
            eyes.vy += (-omega * omega * (eyes.y - target.dy) - 2 * omega * eyes.vy) * h
            eyes.x += eyes.vx * h
            eyes.y += eyes.vy * h
        }
        if target == .zero, eyesCentered {
            eyes = (0, 0, 0, 0)
            following = false
        }
        return true
    }

    private func scheduleBlink() {
        blinkTimer?.invalidate()
        blinkTimer = nil
        guard holding, duckPose == .rest, !isPaused, !AIDuckRigLayer.reducesMotion() else {
            return
        }
        blinkCount += 1
        let delay = 3.2 + Double((blinkCount * 7919) % 26) / 10
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, self.holding, self.duckPose == .rest else {
                return
            }
            self.blinkStart = CACurrentMediaTime()
            self.wake()
            self.scheduleBlink()
        }
        RunLoop.main.add(timer, forMode: .common)
        blinkTimer = timer
    }

    private func scheduleIdle() {
        idleTimer?.invalidate()
        idleTimer = nil
        guard idleMorphInterval > 0, duckPose == .rest, !isPaused else {
            return
        }
        let timer = Timer(timeInterval: idleMorphInterval, repeats: false) { [weak self] _ in
            guard let self, self.duckPose == .rest, !self.isPaused else {
                return
            }
            if !self.eyesCentered || CACurrentMediaTime() - self.lastMove < 2 || !self.words.isEmpty {
                self.scheduleIdle()
                return
            }
            self.holding = false
            self.following = false
            self.blinkTimer?.invalidate()
            self.blinkTimer = nil
            self.start(AIDuckPlanner.ping(style: self.duckStyle), at: self.shownPosition)
        }
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }

    static func mouth(at now: CFTimeInterval, words: [(start: CFTimeInterval, shape: Int)]) -> (open: Float, shape: Int) {
        var open: Float = 0
        var shape = 0
        for word in words {
            let t = now - word.start
            guard t >= 0 else {
                continue
            }
            let value: Double
            if t < wordOpen {
                value = t / wordOpen
            } else if t < wordOpen + wordHold {
                value = 1
            } else {
                value = max(0, 1 - (t - wordOpen - wordHold) / wordClose)
            }
            if Float(value) > open {
                open = Float(value)
                shape = word.shape
            }
        }
        return (open * open * (3 - 2 * open), shape)
    }

    func makeFrame(now: CFTimeInterval) -> AIDuckFrameRequest? {
        guard let name = AIDuckRigStore.poseName(clip: shownPosition?.clip ?? duckPose.key(duckStyle)) else {
            return nil
        }
        var frame = AIDuckFrameRequest(pose: name, style: duckStyle, sample: sample)
        frame.dim = dim
        frame.look = SIMD2<Float>(Float(eyes.x), Float(eyes.y)) * Float(2 / AIDuckRigLayer.canvas)
        if let blinkStart {
            let t = Float((now - blinkStart) / 0.16)
            let closed = t < 0.4 ? t / 0.4 : max(0, 1 - (t - 0.4) / 0.6)
            frame.adds["eye.L:closed_t"] = closed
            frame.adds["eye.R:closed_t"] = closed
        }
        if now < happyUntil {
            let t = Float(min(1, (happyUntil - now) / 0.2, (now - (happyUntil - 0.9)) / 0.15))
            frame.adds["eye.L:closed_h"] = max(0, t)
            frame.adds["eye.R:closed_h"] = max(0, t)
        }
        let bubbleShown = shownPosition.map { $0.clip.hasSuffix("-chat") && $0.index != 0 } ?? false
        if duckPose != .chat, !bubbleShown {
            let (open, shape) = AIDuckRigLayer.mouth(at: now, words: words)
            if open > 0 {
                frame.adds["beak:closed"] = -open
                switch shape {
                case 0:
                    frame.adds["beak:loool"] = open * 0.8
                case 1:
                    frame.adds["beak:shoke"] = open * 0.7
                default:
                    frame.adds["beak:loool"] = open * 0.5
                    frame.adds["beak:u"] = open * 0.4
                }
            }
        }
        return frame
    }

    private func render(now: CFTimeInterval) {
        guard AIDuckRigStore.shared.isAvailable, pixelSize.width > 0, pixelSize.height > 0, let frame = makeFrame(now: now) else {
            return
        }
        remote.request(frame, configuration: AIDuckRemote.Configuration(width: pixelSize.width, height: pixelSize.height, colorSpace: displayColorSpace))
    }
}

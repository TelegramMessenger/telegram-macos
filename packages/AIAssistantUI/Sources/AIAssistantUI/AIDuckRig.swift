import InputDataUI
import LoomApp
import PlatformServices
import Foundation

final class AIDuckRig {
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
    var cursor: (() -> AIFloatingPhysics.Vector?)?
    var displayRate: Double = 60

    private var program = AIDuckProgram(runs: [], loop: [])
    private var runIndex = 0
    private var progress: Double = 0
    private var holding = false
    private var sample: Double = 0
    private var link: Timer?
    private var lastTick: CFTimeInterval = 0
    private var eyes = (x: CGFloat(0), y: CGFloat(0), vx: CGFloat(0), vy: CGFloat(0))
    private var following = false
    private var lastCursor: AIFloatingPhysics.Vector?
    private var lastMove: CFTimeInterval = -10
    private var blinkTimer: Timer?
    private var blinkStart: CFTimeInterval?
    private var blinkCount = 0
    private var words: [(start: CFTimeInterval, shape: Int)] = []
    private static let smileDuration: CFTimeInterval = 0.9
    private var happyUntil: CFTimeInterval = 0
    private var dim: Float = 0
    private var drawn = false
    private var dirty = true
    private var pixelSize = (width: 0, height: 0)
    private var beak: SIMD2<Float>?
    private var remoteClient: AIDuckRemote?
    private var remoteGeneration = -1
    var displayColorSpace: LoomColorSpace? {
        didSet {
            guard !AIDuckRig.sameSpace(displayColorSpace, oldValue) else {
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
                blinkTimer?.invalidate()
                blinkTimer = nil
                stopLink()
                remoteClient?.cancelPending()
            } else {
                if holding {
                    scheduleBlink()
                }
                wake()
            }
        }
    }

    let layer = SimpleLayer()

    init() {
        layer.isOpaque = false
        layer.needsDisplayOnBoundsChange = false
    }

    deinit {
        blinkTimer?.invalidate()
        link?.invalidate()
        remoteClient?.close()
    }

    static func sameSpace(_ lhs: LoomColorSpace?, _ rhs: LoomColorSpace?) -> Bool {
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
        withoutLayerActions { layer.contents = image }
        drawn = true
    }

    func layout() {
        let width = Int((layer.bounds.width * layer.contentsScale).rounded())
        let height = Int((layer.bounds.height * layer.contentsScale).rounded())
        guard width > 0, height > 0, pixelSize != (width, height) else {
            return
        }
        pixelSize = (width, height)
        dirty = true
        wake()
    }

    func ensureVisible() {
        guard hasContent, !isPaused, !drawn else {
            return
        }
        dirty = true
        wake()
    }

    func set(style: AIDuckStyle, pose: AIDuckPose, dimmed: Bool) {
        let styleChanged = style != duckStyle || !hasContent
        self.dimmed = dimmed
        let previous = shownPosition
        duckStyle = style
        duckPose = pose
        hasContent = true
        holding = false
        blinkTimer?.invalidate()
        blinkTimer = nil
        following = false
        let from = styleChanged ? previous.flatMap { AIDuckRig.carry($0, to: style) } : previous
        program = AIDuckPlanner.program(from: from, style: style, pose: pose)
        runIndex = 0
        progress = 0
        if program.runs.isEmpty {
            program.runs = program.loop
        }
        dirty = true
        if program.runs.isEmpty, let from {
            hold(from)
        }
        wake()
    }

    static func carry(_ position: AIDuckPosition, to style: AIDuckStyle) -> AIDuckPosition? {
        guard let dash = position.clip.firstIndex(of: "-") else {
            return nil
        }
        return AIDuckPosition(clip: style.rawValue + position.clip[dash...], index: position.index)
    }

    func setMirrored(_ value: Bool) {
        mirrored = value
    }

    private var eyesAllowed: Bool {
        return holding && duckPose == .rest && !dimmed && !isPaused && hasContent
    }

    var eyesCentered: Bool {
        return abs(eyes.x) < 0.05 && abs(eyes.y) < 0.05 && abs(eyes.vx) < 0.5 && abs(eyes.vy) < 0.5
    }

    func look(toward vector: AIFloatingPhysics.Vector?, moved: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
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
        if vector != nil, now - lastMove < 2, !AIDuckRig.reducesMotion() {
            following = true
            wake()
        }
    }

    static func eyeOffset(toward vector: AIFloatingPhysics.Vector) -> AIFloatingPhysics.Vector {
        var x = CGFloat(tanh(Double(vector.dx / 160)))
        var y = CGFloat(tanh(Double(vector.dy / 140)))
        let length = (x * x + y * y).squareRoot()
        if length > 1 {
            x /= length
            y /= length
        }
        return AIFloatingPhysics.Vector(dx: x * reach.width, dy: y * reach.height)
    }

    func speak(words count: Int, every spacing: CFTimeInterval, after delay: CFTimeInterval) {
        guard count > 0, hasContent, !isPaused, !AIDuckRig.reducesMotion() else {
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let gap = max(spacing, AIDuckRig.wordSpacing)
        words.removeAll { now - $0.start > AIDuckRig.wordOpen + AIDuckRig.wordHold + AIDuckRig.wordClose }
        let first = max(now + delay, (words.last?.start ?? 0) + gap)
        for index in 0 ..< min(count, AIDuckRig.wordsPerBatch) {
            words.append((first + Double(index) * gap, (words.count + index) % 3))
        }
        wake()
    }

    func smile() {
        guard hasContent, !isPaused, !AIDuckRig.reducesMotion() else {
            return
        }
        happyUntil = ProcessInfo.processInfo.systemUptime + Self.smileDuration
        wake()
    }

    func beakOffset() -> AIFloatingPhysics.Vector? {
        guard let anchor = beak else {
            return nil
        }
        return AIFloatingPhysics.Vector(dx: CGFloat(anchor.x) * (mirrored ? -1 : 1) * layer.bounds.width / 2, dy: CGFloat(anchor.y) * layer.bounds.height / 2)
    }

    private func wake() {
        guard link == nil, !isPaused, hasContent else {
            return
        }
        lastTick = ProcessInfo.processInfo.systemUptime
        let timer = PlatformTimer.runLoop(after: 1 / min(max(displayRate, 60), 120), repeats: true) { [weak self] _ in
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
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(max(now - lastTick, 0), 0.1)
        lastTick = now
        var moving = advance(dt)
        moving = stepEyes(CGFloat(dt), now: now) || moving
        let dimTarget: Float = dimmed ? 1 : 0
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
            words.removeAll { now - $0.start > AIDuckRig.wordOpen + AIDuckRig.wordHold + AIDuckRig.wordClose }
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
        progress += dt * AIDuckRig.fps * run.rate
        while progress >= Double(run.range.count) {
            progress -= Double(run.range.count)
            runIndex += 1
            if runIndex >= program.runs.count {
                if !program.loop.isEmpty {
                    program.runs = program.loop
                    runIndex = 0
                } else {
                    progress = 0
                    hold(AIDuckPosition(clip: run.clip, index: run.range.upperBound - 1))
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

    private func hold(_ position: AIDuckPosition) {
        shownPosition = position
        sample = Double(AIDuckClipLayout.of(position.clip).sample(position.index))
        holding = true
        dirty = true
        scheduleBlink()
    }

    private func stepEyes(_ dt: CGFloat, now: CFTimeInterval) -> Bool {
        guard following || !eyesCentered else {
            return false
        }
        var target = AIFloatingPhysics.Vector.zero
        if eyesAllowed, !AIDuckRig.reducesMotion(), let vector = cursor?() {
            if let lastCursor, hypot(vector.dx - lastCursor.dx, vector.dy - lastCursor.dy) > 0.5 {
                lastMove = now
            }
            lastCursor = vector
            if now - lastMove < 2 {
                target = AIDuckRig.eyeOffset(toward: mirrored ? AIFloatingPhysics.Vector(dx: -vector.dx, dy: vector.dy) : vector)
            }
        }
        let steps = max(1, Int((dt * 240).rounded(.up)))
        let h = dt / CGFloat(steps)
        let omega = AIDuckRig.omega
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
        guard holding, duckPose == .rest, !isPaused, !AIDuckRig.reducesMotion() else {
            return
        }
        blinkCount += 1
        let delay = 3.2 + Double((blinkCount * 7919) % 26) / 10
        let timer = PlatformTimer.runLoop(after: delay, repeats: false) { [weak self] _ in
            guard let self, self.holding, self.duckPose == .rest else {
                return
            }
            self.blinkStart = ProcessInfo.processInfo.systemUptime
            self.wake()
            self.scheduleBlink()
        }
        RunLoop.main.add(timer, forMode: .common)
        blinkTimer = timer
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
        frame.look = SIMD2<Float>(Float(eyes.x), Float(eyes.y)) * Float(2 / AIDuckRig.canvas)
        if let blinkStart {
            let t = Float((now - blinkStart) / 0.16)
            let closed = t < 0.4 ? t / 0.4 : max(0, 1 - (t - 0.4) / 0.6)
            frame.adds["eye.L:closed_t"] = closed
            frame.adds["eye.R:closed_t"] = closed
        }
        if now < happyUntil {
            let t = Float(min(1, (happyUntil - now) / 0.2, (now - (happyUntil - Self.smileDuration)) / 0.15))
            frame.adds["eye.L:closed_h"] = max(0, t)
            frame.adds["eye.R:closed_h"] = max(0, t)
        }
        let bubbleShown = shownPosition.map { $0.clip.hasSuffix("-chat") && $0.index != 0 } ?? false
        if duckPose != .chat, !bubbleShown {
            let (open, shape) = AIDuckRig.mouth(at: now, words: words)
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

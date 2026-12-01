import Foundation

let dotTau: Float = 2 * Float.pi

func dotClamp(_ x: Float, _ lo: Float, _ hi: Float) -> Float {
    min(max(x, lo), hi)
}

func dotSmoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = dotClamp((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)
}

func dotBump(_ d: Float, _ w: Float) -> Float {
    exp(-(d / w) * (d / w))
}

func dotRemEuclid(_ a: Float, _ b: Float) -> Float {
    let r = a.truncatingRemainder(dividingBy: b)
    return r < 0 ? r + abs(b) : r
}

public enum DotScopeStage: Equatable {
    case recording
    case processing
    case done
    case failed
}

public struct DotScopeFrame {
    public var stage: DotScopeStage
    public var visible: Bool
    public var loudness: Float
    public var reduceMotion: Bool

    public init(stage: DotScopeStage, visible: Bool, loudness: Float, reduceMotion: Bool) {
        self.stage = stage
        self.visible = visible
        self.loudness = loudness
        self.reduceMotion = reduceMotion
    }
}

public struct DotScopePose: Equatable {
    public var width: Float
    public var height: Float
    public var opacity: Float
    public var scale: Float
    public var softness: Float
    public var cool: Float
    public var fail: Float
    public var glow: Float
    public var grid: Float
    public var live: Float
    public var reveal: Float
}

struct DotVoice {
    var level: Float = 0
    var reservoir: Float = 0
    var energy: Float = 0
    var kick: Float = 0
    var kickVelocity: Float = 0
    var band: Float = 0

    mutating func step(_ raw: Float, _ h: Float) {
        let previous = level
        var time: Float = raw > level ? 0.035 : 0.095
        level += (raw - level) * (1 - exp(-h / time))
        let rise = max((level - previous) / h, 0)
        reservoir += (1.75 * level * level - reservoir / 1.8) * h
        energy = 1 - exp(-reservoir * 1.45)
        let w = dotTau * 1.3
        let z: Float = 0.22
        kickVelocity += (-w * w * kick - 2 * z * w * kickVelocity + 15 * rise + 2.2 * level) * h
        kick += kickVelocity * h
        time = raw > band ? 0.025 : 0.14
        band += (raw - band) * (1 - exp(-h / time))
    }
}

struct DotTrace {
    static let speeds: [Float] = [0.8, 1.25, 1.85, 2.6]
    static let base: [Float] = [0.55, 0.42, 0.3, 0.2]

    var envelope: Float = 0
    var amplitude: Float = 0
    var amplitudeVelocity: Float = 0
    var glowFast: Float = 0
    var glowSpring: Float = 0
    var glowSpringVelocity: Float = 0
    var glowSlow: Float = 0
    var glow: Float = 0
    var phases: [Float]
    var history: [Float]
    var head = 0

    init(_ phases: [Float]) {
        self.phases = phases
        history = Array(repeating: 0, count: DotScopeSimulation.history * 5)
    }

    mutating func tick(_ voice: DotVoice, _ live: Float, _ speed: Float, _ tuning: DotScopeTuning, _ h: Float) {
        func follow(_ value: inout Float, _ target: Float, _ rise: Float, _ fall: Float) {
            let time = target > value ? rise : fall
            value += (target - value) * (1 - exp(-h / time))
        }
        follow(&envelope, voice.level, 0.022, tuning.release)
        let w = dotTau * tuning.response
        let z: Float = 0.52
        amplitudeVelocity += (-w * w * (amplitude - envelope) - 2 * z * w * amplitudeVelocity) * h
        amplitude += amplitudeVelocity * h
        follow(&glowFast, voice.level, 0.045, 0.13)
        let gw = dotTau * 3.6
        let gz: Float = 0.5
        glowSpringVelocity += (-gw * gw * (glowSpring - glowFast) - 2 * gz * gw * glowSpringVelocity) * h
        glowSpring += glowSpringVelocity * h
        follow(&glowSlow, voice.level, 0.15, 0.7)
        let swell = 0.8 * max(glowSpring - 0.25, 0) + 0.04 * max(voice.kick, -0.5)
        glow = min(max(swell, 0) + 0.42 * glowSlow + 0.2 * voice.energy, 1.15) * live
        let go = 0.6 + 1.1 * min(envelope * 1.6, 1)
        for c in 0..<4 {
            phases[c] = (phases[c] + h * dotTau * Self.speeds[c] * go * speed).truncatingRemainder(dividingBy: dotTau)
        }
        let emphasis = 0.35 + 0.65 * min(voice.band / (voice.band + 0.06), 2)
        let offset = head * 5
        let amplitude = max(self.amplitude, 0) * live
        history[offset] = amplitude
        for c in 0..<4 {
            history[offset + 1 + c] = amplitude * Self.base[c] * emphasis
        }
        head = (head + 1) % DotScopeSimulation.history
    }

    func past(_ delay: Float, _ channel: Int) -> Float {
        let count = DotScopeSimulation.history
        let d = min(delay / DotScopeSimulation.stepLength, Float(count - 2))
        let i = Int(d.rounded(.down))
        let k = d - Float(i)
        let a = (head + 2 * count - 1 - i) % count
        let b = (a + count - 1) % count
        return history[a * 5 + channel] * (1 - k) + history[b * 5 + channel] * k
    }
}

func dotHermite(_ start: Float, _ speed: Float, _ end: Float, _ t: Float) -> Float {
    let t = dotClamp(t, 0, 1)
    let t2 = t * t
    let t3 = t * t * t
    return (2 * t3 - 3 * t2 + 1) * start
        + (t3 - 2 * t2 + t) * DotScopeSimulation.wipe * speed
        + (3 * t2 - 2 * t3) * end
}

func dotPassPosition(_ p: Float) -> Float {
    0.5 - 0.5 * cos(Float.pi * dotClamp(p, 0, 1))
}

enum DotWorking {
    case flow(offset: Float, spacing: Float)
    case pulse(time: Float, period: Float, speed: Float)

    func light(_ x: Float, _ halfWidth: Float) -> Float {
        switch self {
        case let .flow(offset, spacing):
            let d = dotRemEuclid(x - offset + spacing / 2, spacing) - spacing / 2
            return dotBump(d, 7)
        case let .pulse(time, period, speed):
            let d = abs(x)
            var light: Float = 0
            var age = dotRemEuclid(time, period)
            while age * speed < halfWidth + 12 && age <= time + 1e-4 {
                let radius = age * speed
                let fade = dotSmoothstep(0, DotScopeSimulation.ringBirth, age)
                    * (1 - 0.6 * dotSmoothstep(0.3 * halfWidth, halfWidth, radius))
                light += dotBump(d - radius, 6) * fade
                age += period
            }
            return min(light, 1)
        }
    }
}

enum DotEnvelope {
    case enter(reach: Float, head: Float, unfold: Float)
    case process(iron: Float, front: Float, head: Float)
    case work(working: DotWorking, head: Float, swell: Float, halfWidth: Float)
    case clear(front: Float, head: Float, beam: Float, beamAt: Float, field: Float, working: DotWorking, glow: Float, swell: Float, halfWidth: Float)
}

struct DotScan {
    var helix: Float
    var decay: Float
    var tail: Float
    var grid: Float
    var envelope: DotEnvelope

    func at(_ x: Float) -> (Float, Float, Float) {
        switch envelope {
        case let .enter(reach, head, unfold):
            let d = abs(x)
            let drawn = unfold * (1 - dotSmoothstep(max(reach - 14, 0), max(reach, 0.001), d))
            let amplitude = drawn * (1 - dotSmoothstep(max(reach - 22, 0), max(reach - 3, 0.001), d))
            let beam = head * dotBump(d - reach, 6)
            let swell = 1.8 * unfold * (head / 2.8) * dotBump(d - max(reach - 14, 0), 14)
            return (amplitude, amplitude + beam, swell)
        case let .process(iron, front, head):
            return (iron, iron + head * dotBump(x - front, 5), 0)
        case let .work(working, head, swell, halfWidth):
            let light = working.light(x, halfWidth)
            return (1, 1 + head * light, swell * light)
        case let .clear(front, head, beam, beamAt, field, working, glow, swell, halfWidth):
            let d = abs(x)
            let keep = field * dotSmoothstep(front - 12, front - 2, d)
            let light = working.light(x, halfWidth)
            return (
                keep,
                keep * (1 + glow * light) + head * dotBump(d - front, 6) + beam * dotBump(x - beamAt, 5),
                keep * swell * light
            )
        }
    }
}

public struct DotScopeSimulation {
    static let stepLength: Float = 1.0 / 240.0
    static let history = 512
    static let samplesPerColumn = 3
    static let spatial: [Float] = [1.4, 2.4, 3.8, 5.6]
    static let startWidth: Float = 30
    static let enter: Float = 0.42
    static let wipe: Float = 0.3
    static let passInset: Float = 9
    static let phosphorHead: Float = 0.15
    static let breathPeriod: Float = 5.5
    static let hiddenScale: Float = 0.9
    static let hiddenSoftness: Float = 3
    static let workHelix: Float = 2.6
    static let flowSpacing: Float = 0.7
    static let carrierRest: Float = 0.14
    static let ringBirth: Float = 0.15
    static let beamFade: Float = 0.14

    public private(set) var tuning: DotScopeTuning
    var stage: DotScopeStage = .recording
    var elapsed: Float = 0
    var speedAtDone: Float = 0
    var doneFrom: Float = 0
    var flowOffset: Float = 0
    var flowTurn: Float = 0
    var auto = DotScopeAutoLevel()
    var level: Float = 0
    var voices = [DotVoice(), DotVoice()]
    var traces = [DotTrace([0.1, 1.7, 3.3, 4.6]), DotTrace([2.4, 0.6, 5.1, 1.9])]
    var live: Float = 0
    var carrier: Float = 0
    var time: Float = 0
    var steps: UInt64 = 0
    var pending: Float = 0
    var reduceMotion = false
    public private(set) var columns = 0
    public private(set) var rows = 0
    var head: [Float] = []
    var tail: [Float] = []
    public private(set) var dots: [SIMD2<Float>] = []
    var ys: [Float] = []
    var brightness: [Float] = []
    var grid: Float = 0
    var width = DotSpring.at(DotScopeSimulation.startWidth)
    var opacity = DotSpring.at(0)
    var scale = DotSpring.at(DotScopeSimulation.hiddenScale)
    var softness = DotSpring.at(DotScopeSimulation.hiddenSoftness)
    var cool = DotSpring.at(0)
    var fail = DotSpring.at(0)

    public init(tuning: DotScopeTuning) {
        self.tuning = tuning.clamped()
        resize()
    }

    public mutating func restart(reduceMotion: Bool) {
        let auto = self.auto
        self = DotScopeSimulation(tuning: tuning)
        self.auto = auto
        if reduceMotion {
            scale.jump(1)
            softness.jump(0)
            width.jump(tuning.width)
        }
    }

    public mutating func tune(_ tuning: DotScopeTuning) {
        self.tuning = tuning.clamped()
        resize()
    }

    mutating func resize() {
        let columns = Int(tuning.columns)
        let rows = Int(tuning.rows)
        if columns == self.columns && rows == self.rows {
            return
        }
        self.columns = columns
        self.rows = rows
        let count = columns * rows
        let samples = (columns - 1) * Self.samplesPerColumn + 1
        head = Array(repeating: 0, count: 2 * count)
        tail = Array(repeating: 0, count: 2 * count)
        dots = Array(repeating: SIMD2<Float>(0, 0), count: count)
        ys = Array(repeating: 0, count: 2 * samples)
        brightness = Array(repeating: 0, count: 2 * samples)
    }

    public var pose: DotScopePose {
        DotScopePose(
            width: max(width.x, tuning.height),
            height: tuning.height,
            opacity: dotClamp(opacity.x, 0, 1),
            scale: max(scale.x, 0.01),
            softness: dotClamp(softness.x, 0, Self.hiddenSoftness),
            cool: dotClamp(cool.x, 0, 1),
            fail: dotClamp(fail.x, 0, 1),
            glow: (traces[0].glow + traces[1].glow) / 2 * tuning.glow,
            grid: grid,
            live: live,
            reveal: max((scale.x - Self.hiddenScale) / (1 - Self.hiddenScale), 0)
        )
    }

    public var settled: Bool {
        opacity.target == 0 && opacity.x < 0.002
    }

    public mutating func advance(_ dt: Float, _ frame: DotScopeFrame) {
        if frame.stage != stage {
            if frame.stage == .done {
                armDone()
            }
            if frame.stage == .processing {
                flowOffset = -width.x / 2 - 4
            }
            stage = frame.stage
            elapsed = 0
        }
        reduceMotion = frame.reduceMotion
        pending += dotClamp(dt, 0, 0.25)
        while pending >= Self.stepLength {
            pending -= Self.stepLength
            step(frame)
        }
    }

    mutating func step(_ frame: DotScopeFrame) {
        let h = Self.stepLength
        let tuning = self.tuning
        let recording = stage == .recording && frame.visible
        let level: Float
        if recording {
            if tuning.autoLevel {
                self.level = auto.step(frame.loudness, h, release: tuning.autoRelease, noiseFloor: tuning.noiseFloor)
            } else {
                self.level = DotScopeLevel.fixed(frame.loudness)
            }
            level = dotClamp(self.level * tuning.gain, 0, 1)
        } else {
            self.level = 0
            level = 0
        }
        voices[0].step(level, h)
        voices[1].step(level * 0.85, h)
        let liveTarget: Float = recording ? 1 : 0
        live += (liveTarget - live) * (1 - exp(-h / 0.55))
        let speed = frame.reduceMotion ? 0 : tuning.braidSpeed
        for k in 0..<2 {
            traces[k].tick(voices[k], live, speed, tuning, h)
        }
        let energy = max(voices[0].energy, voices[1].energy)
        let working = stage == .processing || stage == .done
        let flowing = working && tuning.processing == .flow
        flowTurn += ((flowing ? 1 : 0) - flowTurn) * (1 - exp(-h / 0.25))
        if working {
            flowOffset += flowSpeed * h
        }
        let rest = Self.carrierRest + 0.22 * energy
        let turn = rest + (flowTurnHz - rest) * flowTurn
        carrier = (carrier + h * dotTau * turn * speed).truncatingRemainder(dividingBy: dotTau)

        let targetWidth: Float
        switch stage {
        case .recording: targetWidth = tuning.width
        case .processing, .done: targetWidth = tuning.processingWidth
        case .failed: targetWidth = width.target
        }
        let coolTarget: Float = working ? 1 : 0
        let failTarget: Float = stage == .failed ? 1 : 0
        let shown: Float = frame.visible ? 1 : 0
        let fade = DotSpringSpec(tuning.transition, 0)
        let bouncy = DotSpringSpec(tuning.transition, tuning.bounce)
        if frame.reduceMotion {
            width.jump(targetWidth)
            scale.jump(1)
            softness.jump(0)
            opacity.step(to: shown, .reducedFade, h)
            cool.step(to: coolTarget, .reducedFade, h)
            fail.step(to: failTarget, .reducedFade, h)
        } else {
            width.step(to: targetWidth, bouncy, h)
            opacity.step(to: shown, fade, h)
            scale.step(to: frame.visible ? 1 : Self.hiddenScale, bouncy, h)
            softness.step(to: frame.visible ? 0 : Self.hiddenSoftness, fade, h)
            cool.step(to: coolTarget, fade, h)
            fail.step(to: failTarget, fade, h)
        }

        elapsed += h
        time += h
        steps += 1
        if steps % 2 == 0 {
            beam(2 * h)
        }
    }

    var workPeriod: Float {
        2 * max(tuning.shimmerPass, 0.05)
    }

    var flowSpacingWidth: Float {
        Self.flowSpacing * tuning.processingWidth
    }

    var flowSpeed: Float {
        flowSpacingWidth / workPeriod
    }

    var flowTurnHz: Float {
        flowSpeed * tuning.helixCycles / max(width.x, 1)
    }

    var pulseSpeed: Float {
        (tuning.processingWidth / 2 + 12) / (1.4 * workPeriod)
    }

    func working(_ time: Float) -> DotWorking {
        switch tuning.processing {
        case .pulse:
            return .pulse(time: time, period: workPeriod, speed: pulseSpeed)
        case .sweep, .flow:
            return .flow(offset: flowOffset, spacing: flowSpacingWidth)
        }
    }

    mutating func armDone() {
        speedAtDone = 1.5 * pulseSpeed
        doneFrom = stage == .processing ? elapsed : 0
    }

    func processHead(_ elapsed: Float) -> Float {
        let pass = max(tuning.shimmerPass, 0.05)
        return (2.2 + abs(sin(Float.pi * (elapsed / pass + 0.5))))
            * dotSmoothstep(0, 0.14, elapsed)
            * tuning.shimmer
    }

    func processFront(_ elapsed: Float, _ width: Float) -> Float {
        let pass = max(tuning.shimmerPass, 0.05)
        let position = 0.5 - 0.5 * cos(Float.pi * (elapsed / pass + 0.5))
        return -width / 2 + Self.passInset + (width - 2 * Self.passInset) * position
    }

    func scan(_ width: Float) -> DotScan {
        let e = elapsed
        func still(_ helix: Float) -> DotScan {
            DotScan(helix: helix, decay: 1, tail: 1, grid: 1, envelope: .enter(reach: 1e4, head: 0, unfold: 1))
        }
        if stage == .failed || reduceMotion {
            return still(1)
        }
        switch stage {
        case .recording:
            return DotScan(
                helix: 1,
                decay: 1,
                tail: 1,
                grid: min(e / 0.3, 1),
                envelope: .enter(
                    reach: (width / 2 + 12) * dotPassPosition(e / Self.enter),
                    head: 2.8 * (1 - dotSmoothstep(0.08, Self.enter, e)),
                    unfold: dotSmoothstep(0, 0.1, e)
                )
            )
        case .processing where tuning.processing != .sweep:
            let enter = dotSmoothstep(0, 0.35, e)
            return DotScan(
                helix: 1 + (Self.workHelix - 1) * enter,
                decay: 1,
                tail: 1,
                grid: 1,
                envelope: .work(
                    working: working(e),
                    head: 2.5 * dotSmoothstep(0.05, 0.3, e) * tuning.shimmer,
                    swell: 0.9 * enter,
                    halfWidth: width / 2
                )
            )
        case .done:
            let target = width / 2 + 8
            let front = dotHermite(0, speedAtDone, target, e / Self.wipe)
            let sweep = tuning.processing == .sweep
            let beam: Float
            if sweep && doneFrom > 0 {
                beam = processHead(doneFrom + e) * (1 - dotSmoothstep(0, Self.beamFade, e))
            } else {
                beam = 0
            }
            return DotScan(
                helix: sweep ? 0 : Self.workHelix,
                decay: 1 - 0.6 * dotSmoothstep(0, 0.12, e),
                tail: 1 - dotSmoothstep(0, 0.15, e),
                grid: 1 - dotSmoothstep(0.2, 0.4, e),
                envelope: .clear(
                    front: front,
                    head: 2.8 * dotSmoothstep(0, 0.04, e) * (1 - dotSmoothstep(0.22, 0.32, e)),
                    beam: beam,
                    beamAt: processFront(doneFrom + e, width),
                    field: sweep ? 0 : 1,
                    working: working(doneFrom + e),
                    glow: (sweep ? 0 : 2.5) * tuning.shimmer * (1 - dotSmoothstep(0, 0.18, e)),
                    swell: 0.9,
                    halfWidth: width / 2
                )
            )
        case .processing, .failed:
            let iron = 1 - dotSmoothstep(0, 0.28, e)
            let head = processHead(e)
            return DotScan(
                helix: iron,
                decay: 1,
                tail: 1,
                grid: 1,
                envelope: .process(iron: iron, front: processFront(e, width), head: head)
            )
        }
    }

    mutating func beam(_ hb: Float) {
        let columns = self.columns
        let rows = self.rows
        let sub = Self.samplesPerColumn
        let samples = (columns - 1) * sub + 1
        let pitch = tuning.spacing
        let width = max(self.width.x, tuning.height)
        let scan = self.scan(width)
        grid = scan.grid
        let mid = (Float(rows) - 1) / 2
        let half = mid - 0.55
        let breath: Float = reduceMotion ? 0.5 : 0.5 + 0.5 * sin(time * dotTau / Self.breathPeriod)
        let rest = (0.55 + 0.35 * breath) * (0.4 + 0.6 * live) * scan.helix
        let halfWidth = width / 2
        let helixCycles = tuning.helixCycles
        let historySpeed = tuning.historySpeed
        for k in 0..<2 {
            let trace = traces[k]
            let sign: Float = k == 0 ? 1 : -1
            let base = k * samples
            for s in 0..<samples {
                let x = (Float(s) / Float(sub) - (Float(columns) - 1) / 2) * pitch
                if abs(x) > halfWidth {
                    ys[base + s] = mid
                    brightness[base + s] = 0
                    continue
                }
                let (amplitude, bright, swell) = scan.at(x)
                let own = abs(x)
                let xn = (x + halfWidth) / width
                let ends = min(
                    dotSmoothstep(-halfWidth + 3, -halfWidth + 17, x),
                    dotSmoothstep(-halfWidth + 3, -halfWidth + 17, -x)
                )
                let reach = 1 - 0.8 * dotSmoothstep(14, halfWidth, own)
                let delay = own / historySpeed
                let a = trace.past(delay, 0)
                var spread: Float = 0
                for c in 0..<4 {
                    spread += trace.past(delay, 1 + c) * sin(dotTau * Self.spatial[c] * xn - trace.phases[c])
                }
                let helix = (rest + swell + half * 0.55 * a * reach) * sin(dotTau * helixCycles * xn - carrier)
                let y = half * tanh((helix + half * 0.7 * spread * reach) / half) * ends * amplitude
                ys[base + s] = mid - sign * y
                let spatial = (0.3 + 0.7 * min(a * 1.8, 1)) * (0.45 + 0.55 * ends)
                brightness[base + s] = spatial * amplitude + 0.36 * max(bright - amplitude, 0)
            }
            for s in 0..<samples {
                let slope = (ys[base + min(s + 1, samples - 1)] - ys[base + max(s - 1, 0)]) * Float(sub) / 2
                brightness[base + s] *= 1 - 0.55 + 0.55 / (1 + 0.22 * slope * slope).squareRoot()
            }
        }

        let headKeep = exp(-hb / (Self.phosphorHead * scan.decay))
        let tailKeep = exp(-hb / (tuning.phosphor * scan.decay))
        let dx = 1 / Float(sub)
        let count = columns * rows
        for i in 0..<columns {
            let s0 = max(i - 3, 0) * sub
            let s1 = min((i + 3) * sub, samples - 1)
            for j in 0..<rows {
                let n = j * columns + i
                var now: Float = 0
                var total: Float = 0
                var lit: [Float] = [0, 0]
                for k in 0..<2 {
                    let base = k * samples
                    var best = Float.greatestFiniteMagnitude
                    var nearest = i * sub
                    for s in s0..<s1 {
                        let ay = ys[base + s]
                        let dy = ys[base + s + 1] - ay
                        let px = Float(i) - Float(s) * dx
                        let py = Float(j) - ay
                        let t = dotClamp((px * dx + py * dy) / (dx * dx + dy * dy), 0, 1)
                        let ex = px - t * dx
                        let ey = py - t * dy
                        let d2 = ex * ex + ey * ey
                        if d2 < best {
                            best = d2
                            nearest = s
                        }
                    }
                    let lightness = brightness[base + nearest]
                    let onBeam = exp(-best / 0.25)
                    let instant = min(onBeam + 0.5 * exp(-best.squareRoot() / 0.8), 1.2) * lightness
                    let core = onBeam * lightness
                    let index = k * count + n
                    head[index] = max(head[index] * headKeep, core)
                    tail[index] = max(tail[index] * tailKeep, core)
                    let light = max(max(instant, head[index]), 0.55 * scan.tail * tail[index])
                    lit[k] = light
                    now += instant
                    total += light
                }
                let power = 1 - (1 - min(lit[0], 1)) * (1 - min(lit[1], 1))
                dots[n] = SIMD2<Float>(dotClamp(power, 0, 1), min(now / max(total, 1e-4), 1))
            }
        }
    }
}

public struct DotScopePalette: Equatable {
    public var base: SIMD3<Float>
    public var core: SIMD3<Float>
    public var plate: SIMD4<Float>
    public var rim: SIMD4<Float>
    public var shadow: SIMD4<Float>

    static func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> {
        SIMD3<Float>(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t)
    }

    static func saturate(_ color: SIMD3<Float>, _ amount: Float) -> SIMD3<Float> {
        let luma = 0.2126 * color.x + 0.7152 * color.y + 0.0722 * color.z
        return SIMD3<Float>(
            dotClamp(luma + (color.x - luma) * amount, 0, 1),
            dotClamp(luma + (color.y - luma) * amount, 0, 1),
            dotClamp(luma + (color.z - luma) * amount, 0, 1)
        )
    }

    public init(dark: Bool, pose: DotScopePose, saturation: Float) {
        let you: SIMD3<Float>
        let youCore: SIMD3<Float>
        let agent: SIMD3<Float>
        let agentCore: SIMD3<Float>
        let coral: SIMD3<Float>
        let coralCore: SIMD3<Float>
        if dark {
            you = SIMD3(0.86, 0.83, 0.77)
            youCore = SIMD3(0.98, 0.96, 0.92)
            agent = SIMD3(0.70, 0.78, 0.90)
            agentCore = SIMD3(0.92, 0.95, 1.0)
            coral = SIMD3(1.0, 0.38, 0.31)
            coralCore = SIMD3(1.0, 0.66, 0.6)
            plate = SIMD4(17.0 / 255.0, 17.0 / 255.0, 20.0 / 255.0, 0.94)
            rim = SIMD4(1, 1, 1, 0.11)
            shadow = SIMD4(0, 0, 0, 0.5)
        } else {
            you = SIMD3(0.62, 0.53, 0.40)
            youCore = SIMD3(0.47, 0.38, 0.26)
            agent = SIMD3(0.40, 0.47, 0.58)
            agentCore = SIMD3(0.24, 0.31, 0.43)
            coral = SIMD3(0.9, 0.27, 0.21)
            coralCore = SIMD3(0.7, 0.18, 0.13)
            plate = SIMD4(252.0 / 255.0, 251.0 / 255.0, 249.0 / 255.0, 0.96)
            rim = SIMD4(0, 0, 0, 0.09)
            shadow = SIMD4(20.0 / 255.0, 24.0 / 255.0, 40.0 / 255.0, 0.2)
        }
        let base = Self.mix(Self.mix(you, agent, pose.cool), coral, pose.fail)
        let core = Self.mix(Self.mix(youCore, agentCore, pose.cool), coralCore, pose.fail)
        self.base = Self.saturate(base, saturation)
        self.core = Self.saturate(core, saturation)
    }
}

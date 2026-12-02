import Cocoa
import TGUIKit

enum ChatLoomDrawnActivitySpring {
    static func displacement(mass: Double, stiffness: Double, damping: Double, at t: Double) -> Double {
        let omega = sqrt(stiffness / mass)
        let zeta = min(1, damping / (2 * sqrt(stiffness * mass)))
        if zeta < 1 {
            let wd = omega * sqrt(1 - zeta * zeta)
            return exp(-zeta * omega * t) * (cos(wd * t) + zeta * omega / wd * sin(wd * t))
        }
        return (1 + omega * t) * exp(-omega * t)
    }

    static let bounceSettling: Double = {
        let animation = CASpringAnimation(keyPath: "transform")
        animation.mass = 5
        animation.stiffness = 900
        animation.damping = 88
        animation.initialVelocity = 0
        return animation.settlingDuration
    }()

    static func legacy(from: Double, to: Double, samples: Int = 40) -> [Double] {
        (0 ... samples).map { to + (from - to) * displacement(mass: 3, stiffness: 1000, damping: 500, at: 0.5 * Double($0) / Double(samples)) }
    }

    static func bounce(from: Double, to: Double, samples: Int = 60) -> [Double] {
        (0 ... samples).map { to + (from - to) * displacement(mass: 5, stiffness: 900, damping: 88, at: bounceSettling * Double($0) / Double(samples)) }
    }

    static func times(_ samples: Int) -> [Double] {
        (0 ... samples).map { Double($0) / Double(samples) }
    }
}

enum ChatLoomDrawnActivityKeys {
    typealias Keyframes = ChatLoomDrawnCard.Keyframes

    static let center = CGPoint(x: 0.5, y: 0.5)
    static let rollMotion: Double = 0.4
    static let rollAlpha: Double = 0.18
    static let rollBlurIn: Double = 0.2
    static let rollBlur: Double = 6
    static let rollOffset: CGFloat = 0.4
    static let rollDelayPerPoint: Double = 0.002
    static let wavePeriod: Double = 1.7
    static let waveWidth: Double = 2.2
    static let swapInterval: Double = 0.07
    static let resolveStagger: Double = 0.028
    static let resolveDuration: Double = 0.12
    static let baseAlpha: Double = 0.45
    static let dotsInterval: Double = 0.42
    static let edge: Double = 0.0001

    static func fade(since: Double, from: Double = 0, to: Double = 1, duration: Double, curve: String = "easeOut", base: Double = 1) -> Keyframes {
        var keys = Keyframes()
        keys.base = base
        keys.opacity = [from, to]
        keys.opacityTimes = [0, 1]
        keys.opacityDuration = duration
        keys.opacityCurve = curve
        keys.since = since
        return keys
    }

    static func rise(since: Double, from: Double, move: Double, fade fadeDuration: Double?) -> Keyframes {
        var keys = fadeDuration.map { fade(since: since, duration: $0) } ?? Keyframes()
        keys.since = since
        keys.y = ChatLoomDrawnActivitySpring.legacy(from: from, to: 0)
        keys.times = ChatLoomDrawnActivitySpring.times(40)
        keys.duration = move
        return keys
    }

    static func pop(since: Double, from: Double, duration: Double, fades: Bool) -> Keyframes {
        var keys = fades ? fade(since: since, duration: 0.2) : Keyframes()
        keys.since = since
        keys.scale = ChatLoomDrawnActivitySpring.bounce(from: from, to: 1)
        keys.times = ChatLoomDrawnActivitySpring.times(60)
        keys.duration = duration
        keys.anchor = center
        return keys
    }

    static func shift(since: Double, from: CGPoint, to: CGPoint, move: Double, fade: (from: Double, to: Double, duration: Double), base: Double = 1) -> Keyframes {
        var keys = self.fade(since: since, from: fade.from, to: fade.to, duration: fade.duration, base: base)
        keys.x = ChatLoomDrawnActivitySpring.legacy(from: Double(from.x), to: Double(to.x))
        keys.y = ChatLoomDrawnActivitySpring.legacy(from: Double(from.y), to: Double(to.y))
        keys.times = ChatLoomDrawnActivitySpring.times(40)
        keys.duration = move
        return keys
    }

    static func roll(entering: Bool, height: CGFloat, since: Double, delay: Double) -> Keyframes {
        let shift = Double(height * rollOffset)
        var keys = Keyframes()
        keys.base = entering ? 1 : 0
        keys.opacity = entering ? [0, 1] : [1, 0]
        keys.opacityTimes = [0, 1]
        keys.opacityDuration = rollAlpha
        keys.opacityCurve = "easeInOut"
        keys.blur = entering ? [rollBlur, 0] : [0, rollBlur]
        keys.blurDuration = entering ? rollBlurIn : rollAlpha
        keys.scale = entering ? ChatLoomDrawnActivitySpring.legacy(from: 0.001, to: 1) : ChatLoomDrawnActivitySpring.legacy(from: 1, to: 0.01)
        keys.y = entering ? ChatLoomDrawnActivitySpring.legacy(from: shift, to: 0) : ChatLoomDrawnActivitySpring.legacy(from: 0, to: -shift)
        keys.times = ChatLoomDrawnActivitySpring.times(40)
        keys.duration = rollMotion
        keys.since = since
        keys.delay = delay
        return keys
    }

    static func waveAlpha(index: Int, count: Int, phase: Double) -> Double {
        let travel = Double(count) + waveWidth * 4
        let distance = Double(index) - (phase * travel - waveWidth * 2)
        return baseAlpha + (1 - baseAlpha) * exp(-(distance * distance) / (2 * waveWidth * waveWidth))
    }

    static func scrambleWindow(index: Int, count: Int) -> (start: Double, end: Double) {
        let travel = Double(count) + waveWidth * 4
        return ((Double(index) - 0.9 + waveWidth * 2) / travel, (Double(index) + 0.9 + waveWidth * 2) / travel)
    }

    static func wave(index: Int, count: Int, symbol: Bool, since: Double) -> Keyframes {
        let window = scrambleWindow(index: index, count: count)
        var times = Set(ChatLoomDrawnActivitySpring.times(48))
        for value in [window.start, window.start + edge, window.end, window.end + edge] where value > 0 && value < 1 {
            times.insert(value)
        }
        let sorted = times.sorted()
        var keys = Keyframes()
        keys.opacity = sorted.map { phase in
            let scrambled = phase > window.start && phase <= window.end
            return scrambled == symbol ? waveAlpha(index: index, count: count, phase: phase) : 0
        }
        keys.opacityTimes = sorted
        keys.opacityDuration = wavePeriod
        keys.since = since
        keys.repeats = true
        return keys
    }

    static func resolveTotal(_ count: Int) -> Double {
        Double(count) * resolveStagger + resolveDuration
    }

    static func resolveMask(_ keys: Keyframes, index: Int, count: Int, since: Double) -> Keyframes {
        var keys = keys
        let total = resolveTotal(count)
        let end = min(1, (Double(index) * resolveStagger + resolveDuration) / total)
        keys.mask = [0, 0, 1, 1]
        keys.maskTimes = [0, max(0, end - edge), end, 1]
        keys.maskDuration = total
        keys.maskSince = since
        return keys
    }

    static func resolveSymbol(index: Int, count: Int, since: Double) -> Keyframes {
        let total = resolveTotal(count)
        let reveal = Double(index) * resolveStagger / total
        let end = min(1, (Double(index) * resolveStagger + resolveDuration) / total)
        let early = baseAlpha + (1 - baseAlpha) * 0.4
        var keys = Keyframes()
        keys.base = 0
        keys.opacity = [early, early, 1, 1, 0, 0]
        keys.opacityTimes = [0, max(0, reveal - edge), reveal, max(reveal, end - edge), end, 1]
        keys.opacityDuration = total
        keys.since = since
        return keys
    }

    static func dot(_ index: Int, since: Double) -> Keyframes {
        var keys = Keyframes()
        let on = Double(index) / 3
        keys.opacity = index == 0 ? [0.75, 0.75] : [0, 0, 0.75, 0.75]
        keys.opacityTimes = index == 0 ? [0, 1] : [0, on - edge, on, 1]
        keys.opacityDuration = dotsInterval * 3
        keys.since = since
        keys.repeats = true
        return keys
    }

    static func constant(_ alpha: Double) -> Keyframes {
        var keys = Keyframes()
        keys.opacity = [alpha, alpha]
        keys.opacityTimes = [0, 1]
        keys.opacityDuration = 1
        keys.repeats = true
        return keys
    }

    static func symbolIndex(_ index: Int, count: Int, symbols: Int) -> Int {
        guard symbols > 0 else { return 0 }
        let window = scrambleWindow(index: index, count: count)
        let swap = Int(window.start * wavePeriod / swapInterval)
        return abs(index &* 31 &+ swap &* 17) % symbols
    }
}

import Foundation
import LoomGeometry

public struct BurstSimulation {
    public enum Effect { case confetti, strike }

    public struct Particle: Equatable {
        public let sprite: Int
        public let size: CGSize
        public let mass: Float
        public let spin: Float
        public var position: CGPoint
        public var velocity: SIMD2<Float>
        public var rotation: Float = 0
        public var scale: CGFloat = 1
        public var opacity: Float = 1
    }

    private struct Generator {
        var seed: UInt64

        mutating func sample(_ low: Float, _ high: Float) -> Float {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return low + (high - low) * (Float(seed >> 40) / 16777216)
        }
    }

    private let effect: Effect
    private let height: CGFloat
    private var trajectories: [Particle] = []
    public private(set) var hidden = false
    public var firstStep: Double? { effect == .strike && !trajectories.isEmpty ? 1.0 / 60 : nil }
    public var particles: [Particle] { hidden ? [] : trajectories }
    private var generator: Generator
    private var time: Float = 0
    private var turbulence = [Float](repeating: 0, count: 20)

    public init(_ effect: Effect, size: CGSize, stars: Bool = false, reduceMotion: Bool, seed: UInt64) {
        self.effect = effect
        height = size.height
        generator = Generator(seed: seed)
        let w = size.width, h = size.height
        hidden = reduceMotion
        guard effect == .strike || !reduceMotion, w >= 1, h >= 1, w <= 65536, h <= 65536 else { return }
        if effect == .strike {
            let radius = max(25, w / 8)
            for i in 0..<7 {
                let side = CGFloat(generator.sample(20, 28))
                let angle = 360 / CGFloat(7) * CGFloat(i)
                let origin = CGPoint(x: w / 2 + radius * sin(angle), y: h / 2 + radius * cos(angle))
                trajectories.append(Particle(sprite: i, size: CGSize(width: side, height: side), mass: generator.sample(40, 50),
                    spin: 0, position: origin, velocity: SIMD2(0, generator.sample(3, 5))))
            }
            return
        }
        let base = Float(h * 0.85), spread = Float(h / 12)
        let angle = Float.pi / 2 + atan(base / Float(w * 0.8))
        trajectories.reserveCapacity(150)
        for i in 0..<150 {
            let sprite = (i < 70 ? i : i - 70) % 8
            let factor = CGFloat(generator.sample(0.8, 1.6))
            let side: CGFloat = stars ? 12 : 8
            let dimensions = CGSize(width: (sprite < 4 ? side : 2) * factor, height: (sprite < 4 ? side : 6) * factor)
            let origin: CGPoint, velocity: SIMD2<Float>, mass: Float
            if i < 70 {
                origin = CGPoint(x: floor(CGFloat(generator.sample(0, Float(w)))), y: -1 - floor(CGFloat(generator.sample(0, Float(h)))))
                velocity = SIMD2(0, generator.sample(3, 5))
                mass = generator.sample(40, 50)
            } else {
                let sign: Float = i < 110 ? 1 : -1
                let speed = generator.sample(1.1, 1.6) * 1200
                let direction = generator.sample(angle - 0.2, angle + 0.2)
                let offset = CGFloat(generator.sample(0, 100))
                origin = CGPoint(x: i < 110 ? -5 - offset : w + 5 + offset, y: CGFloat(generator.sample(base - spread, base + spread)))
                velocity = SIMD2(sign * speed * sin(direction), speed * cos(direction))
                mass = generator.sample(100, 110)
            }
            trajectories.append(Particle(sprite: sprite, size: dimensions, mass: mass, spin: generator.sample(1, 6),
                                      position: origin, velocity: velocity))
        }
    }

    public mutating func advance(_ duration: Double, reduceMotion: Bool) -> Bool {
        if reduceMotion && effect == .strike { hidden = true }
        guard effect == .strike || !reduceMotion, !trajectories.isEmpty, duration.isFinite, time < 12 else { return true }
        guard duration > 0 else { return false }
        let currentTime = time
        let elapsed = Float(min(duration, 0.1))
        time += elapsed
        let frames = elapsed * 60
        let start: Float = effect == .confetti ? 0.27 : 0.05
        let length: Float = effect == .confetti ? 0.9 : 0.2
        let launching = effect == .strike && currentTime < start
        let (dt, damping) = particleSlowdown(time: currentTime, dt: elapsed, start: start, duration: length) ?? (elapsed, launching ? 1.05 : 1)
        let decay = pow(damping, frames)
        let bottom = height + (effect == .confetti ? 30 : 0)
        if effect == .confetti {
            for i in turbulence.indices { turbulence[i] = generator.sample(-9, 9) * frames.squareRoot() }
        }
        let appear = effect == .strike ? Self.appearance(time: currentTime) : 1
        var finished = true
        for i in trajectories.indices {
            var p = trajectories[i]
            p.position.x += CGFloat(p.velocity.x * dt)
            p.position.y += CGFloat(p.velocity.y * dt)
            switch effect {
            case .confetti:
                p.rotation += p.spin * dt
                p.velocity.y += 9.8 * p.mass * dt
                p.velocity.x += turbulence[i % turbulence.count]
            case .strike:
                if launching {
                    let sign: Float = generator.sample(0, 1) < 0.5 ? -1 : 1
                    p.velocity.x += sign * generator.sample(5, 10) * p.mass * dt
                    p.velocity.y -= generator.sample(40, 50) * p.mass * dt
                } else {
                    p.velocity.y += 6 * p.mass * dt
                }
                let fade = currentTime > start + length + 0.35 ? max(0, (p.position.y - height / 2) / (height / 3)) : 0
                let scale = max(0, 1 - fade)
                p.scale = scale * appear
                p.opacity = Float(scale)
            }
            if p.position.y > 0 { p.velocity *= decay }
            if p.position.y < bottom { finished = false }
            trajectories[i] = p
        }
        return finished
    }

    static func appearance(time: Float) -> CGFloat {
        let duration: Float = 0.1
        guard time < duration else {
            return 1
        }
        let eased = ReactionBurstPattern.timingValue(CGFloat(max(0, time) / duration), (0.42, 0, 0.58, 1))
        return 0.1 + 0.9 * eased
    }
}

private func particleSlowdown(time: Float, dt: Float, start: Float, duration: Float) -> (dt: Float, damping: Float)? {
    guard time >= start && time <= start + duration else {
        return nil
    }
    let timestamp = time - start
    let transition: Float
    if timestamp < 0.15 {
        transition = timestamp / 0.15
    } else {
        transition = min(1, (duration - timestamp) / 0.5)
    }
    return (dt * (1 - 0.7 * transition), 1 - 0.06 * transition)
}

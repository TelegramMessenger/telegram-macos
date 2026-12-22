import Cocoa
import LoomAppKit; import FoundationUtils; import Colors
import LoomCore
import LoomUI
import CoreGraphics
import QuartzCore
import TelegramCore
import TelegramContext
import TelegramTheme

public func PlayConfetti(for window: Window, playEffect _: Bool = false, stars: Bool = false) {
    guard let content = window.contentView, content.bounds.width >= 1, content.bounds.height >= 1 else { return }
    content.wantsLayer = true
    let surface = SimpleLayer(frame: content.bounds)
    surface.isGeometryFlipped = !content.isFlipped
    surface.masksToBounds = true
    content.layer?.addSublayer(surface)
    let burst = Confetti(surface: surface, stars: stars)
    surface.didExitHierarchy = { burst.stop() }
}

private struct Vector2 {
    var x: Float
    var y: Float
}

private final class ParticleLayer: SimpleLayer {
    let mass: Float
    var velocity: Vector2
    var angularVelocity: Float
    var rotationAngle: Float = 0.0

    init(size: CGSize, position: CGPoint, mass: Float, velocity: Vector2, angularVelocity: Float) {
        self.mass = mass
        self.velocity = velocity
        self.angularVelocity = angularVelocity
        super.init()
        self.bounds = CGRect(origin: CGPoint(), size: size)
        self.position = position
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private func particleSlowdown(time: Float, dt: Float, start: Float, duration: Float) -> (dt: Float, damping: Float)? {
    guard time >= start && time <= start + duration else {
        return nil
    }
    let timestamp: Float = time - start
    let rampInDuration: Float = 0.15
    let rampOutDuration: Float = 0.5
    let transition: Float
    if timestamp < rampInDuration {
        transition = timestamp / rampInDuration
    } else if timestamp >= duration - rampOutDuration {
        let reverseTransition = (timestamp - (duration - rampOutDuration)) / rampOutDuration
        transition = 1.0 - reverseTransition
    } else {
        transition = 1.0
    }
    let slowdownFactor: Float = 0.3 * transition + 1.0 * (1.0 - transition)
    let dampingFactor: Float = 0.94 * transition + 1.0 * (1.0 - transition)
    return (dt * slowdownFactor, dampingFactor)
}

private final class ParticleAnimation {
    enum Effect {
        case confetti
        case strike
    }

    private let effect: Effect
    var particles: [ParticleLayer] = []
    private var time: Float = 0

    init(_ effect: Effect) {
        self.effect = effect
    }

    func advance(_ duration: CGFloat, boundsHeight: CGFloat, frameHeight: CGFloat) -> Bool {
        let currentTime = time
        let elapsed = Float(duration)
        time += elapsed
        let frames = Float(duration * 60)
        let start: Float = effect == .confetti ? 0.27 : 0.05
        let length: Float = effect == .confetti ? 0.9 : 0.2
        let launching = effect == .strike && currentTime < start
        let (dt, damping) = particleSlowdown(time: currentTime, dt: elapsed, start: start, duration: length) ?? (elapsed, launching ? 1.05 : 1)
        let decay = pow(damping, frames)
        let bottom = boundsHeight + (effect == .confetti ? 30 : 0)
        var finished = true
        withoutLayerActions {
            let turbulence: [Float] = effect == .confetti ? (0..<20).map { _ in Float.random(in: -9..<9) } : []
            for (index, particle) in particles.enumerated() {
                var velocity = particle.velocity
                var position = particle.position
                position.x += CGFloat(velocity.x * dt)
                position.y += CGFloat(velocity.y * dt)
                particle.position = position
                switch effect {
                case .confetti:
                    particle.rotationAngle += particle.angularVelocity * dt
                    particle.transform = CATransform3DMakeRotation(CGFloat(particle.rotationAngle), 0, 0, 1)
                    velocity.y += 9.8 * particle.mass * dt
                    velocity.x += turbulence[index % turbulence.count] * frames.squareRoot()
                case .strike:
                    if launching {
                        let y = -Float.random(in: 40..<50)
                        let x = arc4random64() % 2 == 0 ? -Float.random(in: 5..<10) : Float.random(in: 5..<10)
                        velocity.x += x * particle.mass * dt
                        velocity.y += y * particle.mass * dt
                    } else {
                        velocity.y += 6 * particle.mass * dt
                    }
                    var scale: CGFloat = 1
                    if position.y > frameHeight / 2, currentTime > start + length + 0.35 {
                        scale -= (position.y - frameHeight / 2) / (frameHeight / 3)
                    }
                    let appear = CustomReactionStrikeLayer.appearance(time: currentTime)
                    particle.transform = CATransform3DMakeScale(scale * appear, scale * appear, scale)
                    particle.opacity = Float(scale)
                }
                if position.y > 0 {
                    velocity.x *= decay
                    velocity.y *= decay
                }
                particle.velocity = velocity
                if position.y < bottom {
                    finished = false
                }
            }
        }
        return finished
    }
}

private final class Confetti {
    private weak var surface: SimpleLayer?
    private let particleAnimation = ParticleAnimation(.confetti)
    private var displayLink: LoomFrameLink?
    
    
    init(surface: SimpleLayer, stars: Bool) {
        self.surface = surface
        let frame = surface.bounds
        
        let colors: [PlatformColor] = ([
            0x56CE6B,
            0xCD89D0,
            0x1E9AFF,
            0xFF8724
            ] as [UInt32]).map { PlatformColor($0) }.map { presentation.contentFilter.apply($0) }
        let star = stars ? TelegramThemeHooks.shared.image(.iconPeerPremium).cgImage : nil
        let largeSize = stars ? CGSize(width: 12, height: 12) : CGSize(width: 8, height: 8)
        let sprites = colors.map { ($0, largeSize, star) } + colors.map { ($0, CGSize(width: 2, height: 6), nil as CGImage?) }

        let originXRange = 0 ..< Int(frame.width)
        let originYRange = Int(-frame.height) ..< Int(0)
        let topMassRange: Range<Float> = 40.0 ..< 50.0
        let velocityYRange = Float(3.0) ..< Float(5.0)
        let angularVelocityRange = Float(1.0) ..< Float(6.0)
        let sizeVariation = Float(0.8) ..< Float(1.6)
        
        for i in 0 ..< 70 {
            let (color, size, mask) = sprites[i % sprites.count]
            let sizeScale = CGFloat(Float.random(in: sizeVariation))
            self.add(ParticleLayer(size: CGSize(width: size.width * sizeScale, height: size.height * sizeScale), position: CGPoint(x: CGFloat(Int.random(in: originXRange)), y: CGFloat(Int.random(in: originYRange))), mass: Float.random(in: topMassRange), velocity: Vector2(x: 0.0, y: Float.random(in: velocityYRange)), angularVelocity: Float.random(in: angularVelocityRange)), color: color, mask: mask)
        }
        
        let sideMassRange: Range<Float> = 100.0 ..< 110.0
        let sideOriginYBase: Float = Float(frame.size.height * 8.5 / 10.0)
        let sideOriginYVariation: Float = Float(frame.size.height / 12.0)
        let sideOriginYRange = Float(sideOriginYBase - sideOriginYVariation) ..< Float(sideOriginYBase + sideOriginYVariation)
        let sideOriginXRange = Float(0.0) ..< Float(100.0)
        let sideOriginVelocityValueRange = Float(1.1) ..< Float(1.6)
        let sideOriginVelocityValueScaling: Float = 1200.0
        let sideOriginVelocityBase: Float = Float.pi / 2.0 + atanf(Float(CGFloat(sideOriginYBase) / (frame.size.width * 0.8)))
        let sideOriginVelocityVariation: Float = 0.2
        let sideOriginVelocityAngleRange = Float(sideOriginVelocityBase - sideOriginVelocityVariation) ..< Float(sideOriginVelocityBase + sideOriginVelocityVariation)
        
        for sideIndex in 0 ..< 2 {
            let sideSign: Float = sideIndex == 0 ? 1.0 : -1.0
            let originX: CGFloat = sideIndex == 0 ? -5.0 : (frame.width + 5.0)
            for i in 0 ..< 40 {
                let offsetX = CGFloat(Float.random(in: sideOriginXRange) * (-sideSign))
                let velocityValue = Float.random(in: sideOriginVelocityValueRange) * sideOriginVelocityValueScaling
                let velocityAngle = Float.random(in: sideOriginVelocityAngleRange)
                let velocityX = sideSign * velocityValue * sinf(velocityAngle)
                let velocityY = velocityValue * cosf(velocityAngle)
                let (color, size, mask) = sprites[i % sprites.count]
                let sizeScale = CGFloat(Float.random(in: sizeVariation))
                self.add(ParticleLayer(size: CGSize(width: size.width * sizeScale, height: size.height * sizeScale), position: CGPoint(x: originX + offsetX, y: CGFloat(Float.random(in: sideOriginYRange))), mass: Float.random(in: sideMassRange), velocity: Vector2(x: velocityX, y: velocityY), angularVelocity: Float.random(in: angularVelocityRange)), color: color, mask: mask)
            }
        }
        
        self.displayLink = LoomScreenFrames.shared.link(maxFps: 0, paused: true, { [weak self] duration in
            guard let self, let surface = self.surface else { return }
            if self.particleAnimation.advance(duration, boundsHeight: surface.bounds.height, frameHeight: surface.frame.height) {
                self.stop()
                surface.removeFromSuperlayer()
            }
        })
        
        self.displayLink?.isPaused = false
    }

    private func add(_ particle: ParticleLayer, color: PlatformColor, mask: CGImage?) {
        particle.backgroundColor = color.cgColor
        if let mask {
            let shape = SimpleLayer()
            shape.frame = particle.bounds
            shape.contents = mask
            particle.mask = shape
        } else {
            particle.cornerRadius = particle.bounds.width / 2
        }
        self.particleAnimation.particles.append(particle)
        surface?.addSublayer(particle)
    }

    func stop() { displayLink = nil }
}

final class CustomReactionStrikeLayer: LoomHostedLayer {
    let layer: CALayer = SimpleLayer()
    var onFinish: () -> Void = {}

    private let particleAnimation = ParticleAnimation(.strike)
    private var displayLink: LoomFrameLink?
    private var source: (context: any AccountContextProtocol, fileId: Int64, file: TelegramMediaFile?)?
    private var started = false

    func prepare(context: any AccountContextProtocol, fileId: Int64, file: TelegramMediaFile?) {
        source = (context, fileId, file)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard !started, size.width > 0, size.height > 0, let source else {
            return
        }
        started = true
        play(source.context, source.fileId, source.file, size: size)
    }

    func stop() {
        displayLink?.isPaused = true
        displayLink = nil
    }

    static func appearance(time: Float) -> CGFloat {
        let duration: Float = 0.1
        guard time < duration else {
            return 1
        }
        let eased = ReactionBurstPattern.timingValue(CGFloat(max(0, time) / duration), (0.42, 0, 0.58, 1))
        return 0.1 + 0.9 * eased
    }

    private func play(_ context: any AccountContextProtocol, _ fileId: Int64, _ file: TelegramMediaFile?, size frame: CGSize) {
        let topMassRange: Range<Float> = 40.0 ..< 50.0
        let velocityYRange = Float(3.0) ..< Float(5.0)
        let count: Int = 7
        let r: CGFloat = max(25, frame.width / 8)
        let mid = NSMakePoint(frame.width / 2, frame.height / 2)
        withoutLayerActions {
            for i in 0 ..< count {
                let gotSize = CGFloat.random(in: 20..<28)
                let size = NSMakeSize(gotSize, gotSize)
                let angle = 360.0 / CGFloat(count) * CGFloat(i)
                let point = NSMakePoint(mid.x + r * sin(angle), mid.y + r * cos(angle))
                let sublayer = SceneEffectsHooks.shared.makeInlineStickerLayer(context, fileId, file, size)
                let particle = ParticleLayer(size: size, position: point, mass: Float.random(in: topMassRange), velocity: Vector2(x: 0, y: Float.random(in: velocityYRange)), angularVelocity: 0)
                particle.addSublayer(sublayer)
                self.particleAnimation.particles.append(particle)
                self.layer.addSublayer(particle)
            }
        }

        self.displayLink = LoomScreenFrames.shared.link(maxFps: 0, paused: true, { [weak self] duration in
            self?.step(duration, height: frame.height)
        })
        self.step(1.0 / 60.0, height: frame.height)
        self.displayLink?.isPaused = false
    }

    private func step(_ duration: CGFloat, height: CGFloat) {
        if particleAnimation.advance(duration, boundsHeight: height, frameHeight: height) {
            stop()
            onFinish()
        }
    }
}

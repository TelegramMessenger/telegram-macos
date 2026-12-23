import Foundation

typealias ConfirmationParticleValue = SIMD4<Float>

struct ConfirmationParticleSprite: Equatable {
    var x: Float
    var y: Float
    var radius: Float
    var alpha: Float
    var shade: Float
}

struct ConfirmationParticleInput {
    var size: CGSize
    var progress: CGFloat
    var steps: Int
    var delta: Double
    var reducedMotion: Bool
    var emitting: Bool

    init(size: CGSize, progress: CGFloat, steps: Int = 1, delta: Double = 1 / 60, reducedMotion: Bool = false, emitting: Bool = true) {
        self.size = size
        self.progress = progress
        self.steps = steps
        self.delta = delta
        self.reducedMotion = reducedMotion
        self.emitting = emitting
    }
}

struct ConfirmationParticleFrame: Equatable {
    var values: [ConfirmationParticleValue]
    var sprites: [ConfirmationParticleSprite]
    var spriteBuffer: [Float]
    var width: Float
    var height: Float

    var count: Int { values.count }

    func uniforms(color: SIMD4<Float>, scale: CGFloat, phase: Float, caption: CGRect, canvas: CGSize? = nil,
                  origin: CGPoint = CGPoint(x: 0, y: ConfirmationParticles.overflow)) -> (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) {
        let area = canvas ?? CGSize(width: CGFloat(width), height: CGFloat(height) + ConfirmationParticles.overflow * 2)
        return (color, SIMD4(Float(area.width), Float(area.height), Float(scale), phase),
                SIMD4(Float(caption.minX), Float(caption.minY), Float(caption.width), Float(caption.height)),
                SIMD4(Float(origin.x), Float(origin.y), width, height))
    }

    subscript(index: Int) -> ConfirmationParticleValue {
        values[index]
    }

    subscript(range: ClosedRange<Int>) -> ArraySlice<ConfirmationParticleValue> {
        values[range]
    }

    subscript(range: Range<Int>) -> ArraySlice<ConfirmationParticleValue> {
        values[range]
    }
}

final class ConfirmationParticles {
    static let overflow: CGFloat = 24
    static let stateCount = 242
    static let instanceCount = 120 * 64 + 120 * 32
    static let particleQueue = DispatchQueue(label: "LockdownConfirmation.particles", qos: .userInteractive)
    private var births = [ConfirmationParticleValue](repeating: ConfirmationParticleValue(0, -100, 0, 0), count: ConfirmationParticles.stateCount)
    private var time: Float = 0
    private var cursor = 1
    private var previousEdge: CGFloat = 0

    func advance(size: CGSize, progress: CGFloat, steps: Int, delta: Double = 1 / 60, reduced: Bool = false, emitting: Bool = true) -> ConfirmationParticleFrame {
        advance(ConfirmationParticleInput(size: size, progress: progress, steps: steps, delta: delta, reducedMotion: reduced, emitting: emitting))
    }

    func advance(_ input: ConfirmationParticleInput) -> ConfirmationParticleFrame {
        let size = input.size
        let progress = input.progress
        time += Float(min(input.delta, 0.05) * Double(input.steps))
        let edge = progress > 0 ? 23 + (size.width - 46) * progress : 0
        for column in 0..<120 {
            let x = size.width * (CGFloat(column) + 0.5) / 120
            if x >= edge, x < previousEdge {
                births[122 + column] = ConfirmationParticleValue(time, 1, 0, 0)
            } else if x < edge {
                births[122 + column] = ConfirmationParticleValue(0, 0, 0, 0)
            }
        }
        previousEdge = edge
        births[0] = ConfirmationParticleValue(Float(edge), time, Float(progress), input.reducedMotion ? 1 : 0)
        births[cursor] = ConfirmationParticleValue(Float(edge), time, Float(progress), input.emitting && !input.reducedMotion && progress > 0 && progress < 1 ? 1 : 0)
        cursor = cursor % 120 + 1
        let width = Float(size.width)
        let height = Float(size.height)
        let sprites = Self.sprites(births: births, width: width, height: height)
        var spriteBuffer = [Float](repeating: 0, count: sprites.count * 8)
        for index in sprites.indices {
            let sprite = sprites[index]
            let offset = index * 8
            spriteBuffer[offset] = sprite.x
            spriteBuffer[offset + 1] = sprite.y
            spriteBuffer[offset + 2] = sprite.radius
            spriteBuffer[offset + 3] = sprite.alpha
            spriteBuffer[offset + 4] = sprite.shade
        }
        return ConfirmationParticleFrame(values: births, sprites: sprites, spriteBuffer: spriteBuffer, width: width, height: height)
    }

    private static func hash(_ n: Float) -> Float {
        let value = sin(n * 127.1) * 43758.5453
        return value - floor(value)
    }

    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    private static func step(_ edge: Float, _ x: Float) -> Float {
        x < edge ? 0 : 1
    }

    private static func sprites(births: [ConfirmationParticleValue], width: Float, height: Float) -> [ConfirmationParticleSprite] {
        var sprites: [ConfirmationParticleSprite] = []
        sprites.reserveCapacity(instanceCount)
        let time = births[0].y
        let reduced = births[0].w
        for iid in 0..<instanceCount {
            let restoring = iid >= 7680
            let column = restoring ? (iid - 7680) / 32 : 0
            let restoration = births[122 + column]
            let birth = restoring ? ConfirmationParticleValue((Float(column) + 0.5) * width / 120, restoration.x, 0.5, restoration.y) : births[1 + iid / 64]
            let age = time - birth.y
            let r = hash(Float(iid) + birth.y * 11)
            let seed = r * 60
            let strength = 1 + birth.z * 2
            let life = 0.65 + r * 0.85
            let originX = birth.x - 4 + hash(seed + 2) * 8
            let originY = hash(seed + 3) * height
            let curlX = sin(age * 7 + seed) * age * 5 * strength
            let curlY = cos(age * 5 + seed) * age * 5 * strength
            var motionX = (r - 0.5) * 24 * age + curlX
            var motionY = (12 + r * 16) * age + 12 * age * age + curlY
            var restoreFade: Float = 1
            if restoring {
                let targetX = birth.x + (hash(seed + 8) - 0.5) * width / 120
                let targetY = hash(seed + 3) * height
                let stagger = hash(floor(targetY * 0.5) + Float(column)) * 0.045
                let t = max(0, age - stagger)
                let response = exp(-t * 16) * (cos(t * 18) + 0.35 * sin(t * 18))
                let displacementX = (r - 0.5) * 38
                let displacementY = 18 + hash(seed + 4) * 35
                motionX = targetX + displacementX * response - originX
                motionY = targetY + displacementY * response - originY
                restoreFade = (1 - smoothstep(0.20, 0.32, t)) * step(0, age) * (1 - reduced)
            }
            let radius = (0.22 + r * 0.48) * (0.85 + 0.15 * sin(age * 19 + seed))
            let flicker = sin(age * 23 + seed)
            let alpha = min(max(restoreFade * birth.w * (1 - reduced) * step(Float(iid % 64), 23 + birth.z * 40) * (1 - smoothstep(0.15, life, age)) * (0.55 + 0.45 * flicker * flicker), 0), 1)
            sprites.append(ConfirmationParticleSprite(x: originX + motionX, y: originY + motionY, radius: radius, alpha: alpha, shade: 0.55 + r * 0.35))
        }
        return sprites
    }
}

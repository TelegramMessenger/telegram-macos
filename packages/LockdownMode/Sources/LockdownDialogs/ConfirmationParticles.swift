import Foundation
import TelegramRust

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
    var steps = 1
    var delta: Double = 1 / 60
    var reducedMotion = false
    var emitting = true
}

struct ConfirmationParticleFrame: Equatable {
    var values: [ConfirmationParticleValue]
    var spriteBuffer: [Float]
    var width: Float
    var height: Float

    var sprites: [ConfirmationParticleSprite] {
        let total = spriteBuffer.count / 8
        var result: [ConfirmationParticleSprite] = []
        result.reserveCapacity(total)
        for index in 0 ..< total {
            let offset = index * 8
            result.append(ConfirmationParticleSprite(
                x: spriteBuffer[offset],
                y: spriteBuffer[offset + 1],
                radius: spriteBuffer[offset + 2],
                alpha: spriteBuffer[offset + 3],
                shade: spriteBuffer[offset + 4]
            ))
        }
        return result
    }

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
}

final class ConfirmationParticles {
    static let overflow: CGFloat = 24
    static let stateCount = 242
    static let instanceCount = 120 * 64 + 120 * 32
    static let particleQueue = DispatchQueue(label: "LockdownConfirmation.particles", qos: .userInteractive)
    private let id: UInt64

    init() {
        var empty: UInt8 = 0
        id = telegram_particles_confirm_open(0, &empty, 0).object ?? 0
    }

    deinit { _ = loom_bridge_free(id) }

    func advance(size: CGSize, progress: CGFloat, steps: Int, delta: Double = 1 / 60, reduced: Bool = false, emitting: Bool = true) -> ConfirmationParticleFrame {
        advance(ConfirmationParticleInput(size: size, progress: progress, steps: steps, delta: delta, reducedMotion: reduced, emitting: emitting))
    }

    func advance(_ input: ConfirmationParticleInput) -> ConfirmationParticleFrame {
        let flags: UInt64 = (input.reducedMotion ? 1 : 0) | (input.emitting ? 2 : 0)
        var args = SIMD8<UInt64>(
            Double(input.size.width).bitPattern,
            Double(input.size.height).bitPattern,
            Double(input.progress).bitPattern,
            UInt64(bitPattern: Int64(input.steps)),
            input.delta.bitPattern,
            flags,
            0,
            0
        )
        var values = [ConfirmationParticleValue](repeating: .zero, count: Self.stateCount)
        var spriteBuffer = [Float](repeating: 0, count: Self.instanceCount * 8)
        _ = telegram_particles_confirm_advance(id, &args, 48, &values, Self.stateCount * 16)
        var empty: UInt8 = 0
        _ = telegram_particles_confirm_sprites(id, &empty, 0, &spriteBuffer, Self.instanceCount * 32)
        return ConfirmationParticleFrame(values: values, spriteBuffer: spriteBuffer, width: Float(input.size.width), height: Float(input.size.height))
    }
}

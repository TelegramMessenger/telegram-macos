import Foundation
import TelegramRust

typealias ConfirmationParticleValue = SIMD4<Float>

struct ConfirmationParticleFrame: Equatable {
    var values: [ConfirmationParticleValue]
    var spriteBuffer: [Float]
    var width: Float
    var height: Float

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
        let flags: UInt64 = (reduced ? 1 : 0) | (emitting ? 2 : 0)
        var args = SIMD8<UInt64>(
            Double(size.width).bitPattern,
            Double(size.height).bitPattern,
            Double(progress).bitPattern,
            UInt64(bitPattern: Int64(steps)),
            delta.bitPattern,
            flags,
            0,
            0
        )
        var values = [ConfirmationParticleValue](repeating: .zero, count: Self.stateCount)
        var spriteBuffer = [Float](repeating: 0, count: Self.instanceCount * 8)
        _ = telegram_particles_confirm_advance(id, &args, 48, &values, Self.stateCount * 16)
        var empty: UInt8 = 0
        _ = telegram_particles_confirm_sprites(id, &empty, 0, &spriteBuffer, Self.instanceCount * 32)
        return ConfirmationParticleFrame(values: values, spriteBuffer: spriteBuffer, width: Float(size.width), height: Float(size.height))
    }
}

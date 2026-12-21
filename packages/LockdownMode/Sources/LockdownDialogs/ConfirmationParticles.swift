import Foundation

final class ConfirmationParticles {
    static let overflow: CGFloat = 24
    static let instanceCount = 120 * 64 + 120 * 32
    static let particleQueue = DispatchQueue(label: "LockdownConfirmation.particles", qos: .userInteractive)
    private var births = [SIMD4<Float>](repeating: SIMD4<Float>(0, -100, 0, 0), count: 242)
    private var time: Float = 0
    private var cursor = 1
    private var previousEdge: CGFloat = 0

    func advance(size: CGSize, progress: CGFloat, steps: Int, delta: Double = 1 / 60, reduced: Bool = false, emitting: Bool = true) -> [SIMD4<Float>] {
        time += Float(min(delta, 0.05) * Double(steps))
        let edge = progress > 0 ? 23 + (size.width - 46) * progress : 0
        for column in 0..<120 {
            let x = size.width * (CGFloat(column) + 0.5) / 120
            if x >= edge, x < previousEdge {
                births[122 + column] = SIMD4(time, 1, 0, 0)
            } else if x < edge {
                births[122 + column] = SIMD4(0, 0, 0, 0)
            }
        }
        previousEdge = edge
        births[0] = SIMD4(Float(edge), time, Float(progress), reduced ? 1 : 0)
        births[cursor] = SIMD4(Float(edge), time, Float(progress), emitting && !reduced && progress > 0 && progress < 1 ? 1 : 0)
        cursor = cursor % 120 + 1
        return births
    }
}

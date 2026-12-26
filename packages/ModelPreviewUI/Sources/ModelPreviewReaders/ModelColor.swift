import Foundation

enum ModelColor {
    static func fromLinearDisplayP3(_ color: SIMD3<Float>) -> SIMD3<Float> {
        let red = 1.2249402 * color.x - 0.2249402 * color.y
        let green = -0.0420570 * color.x + 1.0420570 * color.y
        let blue = -0.0196376 * color.x - 0.0786361 * color.y + 1.0982735 * color.z
        return SIMD3(encoded(red), encoded(green), encoded(blue))
    }

    static func fromGamma24(_ color: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(encoded(pow(max(0, color.x), 2.4)), encoded(pow(max(0, color.y), 2.4)), encoded(pow(max(0, color.z), 2.4)))
    }

    static func clamped(_ value: Float, fallback: Float = 1) -> Float {
        value.isFinite ? min(max(value, 0), 1) : fallback
    }

    static func encoded(_ linear: Float) -> Float {
        let value = clamped(linear)
        return value <= 0.0031308 ? 12.92 * value : min(1, 1.055 * pow(value, 1 / 2.4) - 0.055)
    }
}

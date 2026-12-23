import Foundation

enum NeuralVector {
    static func dot(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { a.x * b.x + a.y * b.y }
    static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { a.x * b.x + a.y * b.y + a.z * b.z }
    static func length(_ a: SIMD2<Float>) -> Float { dot(a, a).squareRoot() }
    static func length(_ a: SIMD3<Float>) -> Float { dot(a, a).squareRoot() }
    static func distance(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { length(a - b) }
    static func distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { length(a - b) }
    static func normalize(_ a: SIMD2<Float>) -> SIMD2<Float> { a / length(a) }
    static func normalize(_ a: SIMD3<Float>) -> SIMD3<Float> { a / length(a) }

    static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }
}

import Foundation
#if canImport(LoomSIMD)
import LoomSIMD
#endif

extension SIMD3 where Scalar == Float {
    var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
}

extension Array where Element == Float {
    @inline(__always)
    mutating func append(_ vector: SIMD3<Float>) {
        append(vector.x)
        append(vector.y)
        append(vector.z)
    }
}

enum ModelMath {
    @inline(__always)
    static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }

    @inline(__always)
    static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        (a * b).sum()
    }

    static func linear(_ transform: simd_float4x4) -> simd_float3x3 {
        simd_float3x3(columns: (
            SIMD3(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z),
            SIMD3(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z),
            SIMD3(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z)
        ))
    }

    static func normalTransform(_ transform: simd_float4x4) -> (matrix: simd_float3x3, mirrored: Bool) {
        let linear = linear(transform)
        let determinant = simd_determinant(linear)
        let matrix = abs(determinant) > .leastNormalMagnitude ? linear.inverse.transpose : linear
        return (matrix, determinant < 0)
    }

    static func direction(_ value: SIMD3<Float>) -> SIMD3<Float> {
        let length = simd_length(value)
        return length > 0 && length.isFinite ? value / length : SIMD3(0, 1, 0)
    }

    static func decompose(_ matrix: simd_float4x4) -> (translation: SIMD3<Float>, rotation: SIMD4<Float>, scale: SIMD3<Float>) {
        let translation = SIMD3<Float>(matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z)
        let linear = linear(matrix)
        let columns = linear.columns
        var scale = SIMD3<Float>(simd_length(columns.0), simd_length(columns.1), simd_length(columns.2))
        if simd_determinant(linear) < 0 {
            scale.x = -scale.x
        }
        let rotation = simd_quatf(simd_float3x3(columns: (
            abs(scale.x) > 1e-7 ? columns.0 / scale.x : SIMD3(1, 0, 0),
            abs(scale.y) > 1e-7 ? columns.1 / scale.y : SIMD3(0, 1, 0),
            abs(scale.z) > 1e-7 ? columns.2 / scale.z : SIMD3(0, 0, 1)
        )))
        for axis in 0 ..< 3 where !scale[axis].isFinite {
            scale[axis] = 1
        }
        return (translation.isFinite ? translation : .zero, quaternion(rotation.vector), scale)
    }

    static func realFirstQuaternion(_ w: Float, _ x: Float, _ y: Float, _ z: Float) -> SIMD4<Float> {
        quaternion(SIMD4(x, y, z, w))
    }

    static func quaternion(_ value: SIMD4<Float>) -> SIMD4<Float> {
        let length = simd_length(value)
        guard length.isFinite, length > 1e-6 else { return SIMD4(0, 0, 0, 1) }
        return value / length
    }
}

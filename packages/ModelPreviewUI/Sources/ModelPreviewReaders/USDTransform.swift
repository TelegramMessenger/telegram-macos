import Foundation
#if canImport(LoomSIMD)
import LoomSIMD
#endif

enum USDTransform {
    private static let maxOperations = 64

    static func matrix(_ values: [Double]) -> simd_float4x4? {
        guard values.count == 16 else { return nil }
        func row(_ index: Int) -> SIMD4<Float> {
            SIMD4(Float(values[index * 4]), Float(values[index * 4 + 1]), Float(values[index * 4 + 2]), Float(values[index * 4 + 3]))
        }
        return simd_float4x4(columns: (row(0), row(1), row(2), row(3)))
    }

    static func translation(_ value: SIMD3<Float>) -> simd_float4x4 {
        var result = matrix_identity_float4x4
        result.columns.3 = SIMD4(value.x, value.y, value.z, 1)
        return result
    }

    static func scale(_ value: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4(diagonal: SIMD4(value.x, value.y, value.z, 1))
    }

    static func rotation(axis: Int, degrees: Float) -> simd_float4x4 {
        var direction = SIMD3<Float>.zero
        direction[axis] = 1
        return simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: direction))
    }

    static func local(_ stage: USDStage, _ node: USDNode) throws -> (matrix: simd_float4x4, resets: Bool) {
        var result = matrix_identity_float4x4
        var resets = false
        let order = stage.value(node, "xformOpOrder")?.names ?? []
        guard order.count <= maxOperations else { throw ModelReaderError.tooComplex }
        for entry in order {
            if entry == "!resetXformStack!" {
                resets = true
                result = matrix_identity_float4x4
                continue
            }
            let inverted = entry.hasPrefix("!invert!")
            let name = inverted ? String(entry.dropFirst("!invert!".utf8.count)) : entry
            let parts = name.split(separator: ":")
            guard parts.count >= 2, parts[0] == "xformOp", let values = stage.value(node, name)?.values,
                  let operation = operation(String(parts[1]), values: values) else { continue }
            result = result * (inverted ? operation.inverse : operation)
        }
        return (result, resets)
    }

    private static func operation(_ kind: String, values: [Double]) -> simd_float4x4? {
        guard values.count <= 16 else { return nil }
        let floats = values.map { Float($0) }
        func vector() -> SIMD3<Float>? {
            floats.count == 3 ? SIMD3(floats[0], floats[1], floats[2]) : nil
        }
        switch kind {
        case "translate":
            return vector().map(translation)
        case "scale":
            return vector().map(scale)
        case "rotateX", "rotateY", "rotateZ":
            guard floats.count == 1, let letter = kind.utf8.last else { return nil }
            return rotation(axis: Int(letter - UInt8(ascii: "X")), degrees: floats[0])
        case "rotateXYZ", "rotateXZY", "rotateYXZ", "rotateYZX", "rotateZXY", "rotateZYX":
            guard let angles = vector() else { return nil }
            return kind.utf8.suffix(3).reduce(matrix_identity_float4x4) { result, letter in
                let axis = Int(letter - UInt8(ascii: "X"))
                return rotation(axis: axis, degrees: angles[axis]) * result
            }
        case "orient":
            guard floats.count == 4 else { return nil }
            let quaternion = ModelMath.quaternion(SIMD4(floats[1], floats[2], floats[3], floats[0]))
            return simd_float4x4(simd_quatf(vector: quaternion))
        case "transform":
            return matrix(values)
        default:
            return nil
        }
    }
}

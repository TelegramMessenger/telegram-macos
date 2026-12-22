import LoomModelPayload

public struct ModelPreviewStatistics: Equatable {
    public var meshCount: Int
    public var vertexCount: Int
    public var triangleCount: Int
    public var boundsMin: SIMD3<Float>
    public var boundsMax: SIMD3<Float>

    public init(meshCount: Int, vertexCount: Int, triangleCount: Int, boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>) {
        self.meshCount = meshCount
        self.vertexCount = vertexCount
        self.triangleCount = triangleCount
        self.boundsMin = boundsMin
        self.boundsMax = boundsMax
    }

    public var dimensions: SIMD3<Float> {
        return boundsMax - boundsMin
    }

    public var center: SIMD3<Float> {
        return (boundsMin + boundsMax) / 2
    }

    public var radius: Float {
        return (dimensions * dimensions).sum().squareRoot() / 2
    }

    public init?(payload: ModelPreviewPayload) {
        var minValue = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var maxValue = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        var vertexCount = 0
        var triangleCount = 0
        for mesh in payload.meshes {
            vertexCount += mesh.vertexCount
            triangleCount += mesh.triangleCount
            let positions = mesh.positions
            var index = 0
            while index + 2 < positions.count {
                let value = SIMD3<Float>(positions[index], positions[index + 1], positions[index + 2])
                minValue = pointwiseMin(minValue, value)
                maxValue = pointwiseMax(maxValue, value)
                index += 3
            }
        }
        guard vertexCount > 0, minValue.x <= maxValue.x, minValue.y <= maxValue.y, minValue.z <= maxValue.z else {
            return nil
        }
        self.init(meshCount: payload.meshes.count, vertexCount: vertexCount, triangleCount: triangleCount, boundsMin: minValue, boundsMax: maxValue)
    }
}

enum ModelPreviewGeometry {
    static func computeNormals(positions: [Float], indices: [UInt32]) -> [Float] {
        let vertexCount = positions.count / 3
        var accumulated = [SIMD3<Float>](repeating: .zero, count: vertexCount)
        let point = { (index: Int) -> SIMD3<Float> in
            SIMD3(positions[index * 3], positions[index * 3 + 1], positions[index * 3 + 2])
        }
        var triangle = 0
        while triangle + 2 < indices.count {
            let a = Int(indices[triangle]), b = Int(indices[triangle + 1]), c = Int(indices[triangle + 2])
            if a < vertexCount, b < vertexCount, c < vertexCount {
                let ab = point(b) - point(a)
                let ac = point(c) - point(a)
                let normal = SIMD3<Float>(
                    ab.y * ac.z - ab.z * ac.y,
                    ab.z * ac.x - ab.x * ac.z,
                    ab.x * ac.y - ab.y * ac.x
                )
                if normal.x.isFinite, normal.y.isFinite, normal.z.isFinite {
                    accumulated[a] += normal
                    accumulated[b] += normal
                    accumulated[c] += normal
                }
            }
            triangle += 3
        }
        var result = [Float](repeating: 0, count: vertexCount * 3)
        for index in 0 ..< vertexCount {
            let sum = accumulated[index]
            let length = (sum * sum).sum().squareRoot()
            let normal = length > 0 && length.isFinite ? sum / length : SIMD3<Float>(0, 1, 0)
            result[index * 3] = normal.x
            result[index * 3 + 1] = normal.y
            result[index * 3 + 2] = normal.z
        }
        return result
    }
}

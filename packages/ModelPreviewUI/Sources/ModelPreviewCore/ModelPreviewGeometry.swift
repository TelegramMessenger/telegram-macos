import LoomModelPayload

public struct ModelPreviewStatistics: Equatable {
    public var meshCount: Int
    public var vertexCount: Int
    public var triangleCount: Int
    public var boundsMin: SIMD3<Float>
    public var boundsMax: SIMD3<Float>

    init(_ summary: ModelPreviewSummary) {
        meshCount = summary.meshes
        vertexCount = summary.vertices
        triangleCount = summary.triangles
        boundsMin = summary.lower
        boundsMax = summary.upper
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
}

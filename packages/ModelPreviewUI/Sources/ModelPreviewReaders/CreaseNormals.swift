#if canImport(LoomSIMD)
import LoomSIMD
#endif

enum CreaseNormals {
    private static let threshold: Float = 0.6
    private static let maxFacesPerVertex = 64

    static func generate(_ source: inout ModelMeshSource, corners: inout [ModelCorner]) {
        let vertexCount = source.vertexCount
        var faces = [SIMD3<Float>](repeating: .zero, count: corners.count / 3)
        var counts = [Int32](repeating: 0, count: vertexCount + 1)
        func point(_ index: Int) -> SIMD3<Float> {
            SIMD3(source.positions[index * 3], source.positions[index * 3 + 1], source.positions[index * 3 + 2])
        }
        for face in faces.indices {
            let a = Int(corners[face * 3].position), b = Int(corners[face * 3 + 1].position), c = Int(corners[face * 3 + 2].position)
            guard a < vertexCount, b < vertexCount, c < vertexCount else { continue }
            let normal = PolygonTriangulation.cross(point(b) - point(a), point(c) - point(a))
            let length = simd_length(normal)
            faces[face] = length > 0 && length.isFinite ? normal / length : .zero
            counts[a] += 1
            counts[b] += 1
            counts[c] += 1
        }
        var starts = [Int32](repeating: 0, count: vertexCount + 1)
        for vertex in 0 ..< vertexCount {
            starts[vertex + 1] = starts[vertex] + counts[vertex]
        }
        var filled = starts
        var adjacent = [Int32](repeating: 0, count: Int(starts[vertexCount]))
        for (index, corner) in corners.prefix(faces.count * 3).enumerated() {
            let a = corners[index / 3 * 3].position, b = corners[index / 3 * 3 + 1].position, c = corners[index / 3 * 3 + 2].position
            guard a < vertexCount, b < vertexCount, c < vertexCount else { continue }
            let vertex = Int(corner.position)
            adjacent[Int(filled[vertex])] = Int32(index / 3)
            filled[vertex] += 1
        }
        source.normals = []
        var found: [SIMD3<Float>: UInt32] = [:]
        for index in corners.indices {
            let vertex = Int(corners[index].position)
            guard index / 3 < faces.count, vertex < vertexCount else { continue }
            let face = faces[index / 3]
            var sum = SIMD3<Float>.zero
            let range = Int(starts[vertex]) ..< Int(starts[vertex + 1])
            for other in adjacent[range].prefix(maxFacesPerVertex) where PolygonTriangulation.dot(faces[Int(other)], face) >= threshold {
                sum += faces[Int(other)]
            }
            let normal = ModelMath.direction(sum)
            if let existing = found[normal] {
                corners[index].normal = existing
            } else {
                let next = UInt32(source.normals.count / 3)
                found[normal] = next
                source.normals.append(contentsOf: [normal.x, normal.y, normal.z])
                corners[index].normal = next
            }
        }
    }
}

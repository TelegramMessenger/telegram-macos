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
        for face in faces.indices {
            let a = Int(corners[face * 3].position), b = Int(corners[face * 3 + 1].position), c = Int(corners[face * 3 + 2].position)
            guard a < vertexCount, b < vertexCount, c < vertexCount else { continue }
            let normal = PolygonTriangulation.cross(source.point(b) - source.point(a), source.point(c) - source.point(a))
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
        var table = IndexTable()
        var found: [SIMD3<Float>] = []
        for index in corners.indices {
            let vertex = Int(corners[index].position)
            guard index / 3 < faces.count, vertex < vertexCount else { continue }
            let face = faces[index / 3]
            var sum = SIMD3<Float>.zero
            let start = Int(starts[vertex]), end = min(Int(starts[vertex + 1]), start + maxFacesPerVertex)
            for place in start ..< end {
                let other = faces[Int(adjacent[place])]
                if PolygonTriangulation.dot(other, face) >= threshold { sum += other }
            }
            let normal = ModelMath.direction(sum)
            let bits = normal + 0
            let hash = IndexTable.hash(table.seed, UInt64(bits.x.bitPattern) << 32 | UInt64(bits.y.bitPattern), UInt64(bits.z.bitPattern))
            let next = found.count, existing = table.index(hash, next: next) { found[$0] == normal }
            if existing == next {
                found.append(normal)
                source.normals.append(normal.x)
                source.normals.append(normal.y)
                source.normals.append(normal.z)
            }
            corners[index].normal = UInt32(existing)
        }
    }
}

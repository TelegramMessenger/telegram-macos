import LoomModelPayload

enum STLReader {
    private static let headerBytes = 84
    private static let facetBytes = 50

    static func read(_ bytes: [UInt8], into assembly: inout ModelAssembly) throws {
        var source = ModelMeshSource()
        if isBinary(bytes) {
            try readBinary(bytes, limits: assembly.limits, into: &source)
        } else {
            try readASCII(bytes, limits: assembly.limits, into: &source)
        }
        let corners = (0 ..< UInt32(source.vertexCount)).map { ModelCorner(position: $0, normal: $0) }
        try assembly.add(source, corners: corners, material: try assembly.defaultMaterial())
    }

    private static func facetCount(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= headerBytes else { return nil }
        var cursor = ByteCursor(bytes, offset: 80)
        return (try? cursor.u32()).map(Int.init)
    }

    private static func isBinary(_ bytes: [UInt8]) -> Bool {
        if let count = facetCount(bytes), bytes.count == headerBytes + count * facetBytes {
            return true
        }
        var cursor = ByteCursor(bytes)
        guard let first = cursor.word() else { return true }
        return cursor.key(first) != ByteCursor.key("solid")
    }

    private static func append(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, normal: SIMD3<Float>, to source: inout ModelMeshSource) {
        let finite = normal.x.isFinite && normal.y.isFinite && normal.z.isFinite && normal != .zero
        let facet = finite ? normal : ModelMath.direction(cross(b - a, c - a))
        append(a, to: &source.positions)
        append(b, to: &source.positions)
        append(c, to: &source.positions)
        for _ in 0 ..< 3 { append(facet, to: &source.normals) }
    }

    private static func append(_ vector: SIMD3<Float>, to values: inout [Float]) {
        values.append(vector.x)
        values.append(vector.y)
        values.append(vector.z)
    }

    private static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }

    private static func readBinary(_ bytes: [UInt8], limits: ModelPreviewLimits, into source: inout ModelMeshSource) throws {
        guard let count = facetCount(bytes) else { throw ModelReaderError.malformed }
        guard count <= limits.maxTriangles, count <= limits.maxVertices / 3 else { throw ModelReaderError.tooComplex }
        guard count <= (bytes.count - headerBytes) / facetBytes else { throw ModelReaderError.malformed }
        var cursor = ByteCursor(bytes, offset: headerBytes)
        source.positions.reserveCapacity(count * 9)
        source.normals.reserveCapacity(count * 9)
        for _ in 0 ..< count {
            let normal = try vector(&cursor)
            let a = try vector(&cursor), b = try vector(&cursor), c = try vector(&cursor)
            _ = try cursor.u16()
            append(a, b, c, normal: normal, to: &source)
        }
    }

    private static func vector(_ cursor: inout ByteCursor) throws -> SIMD3<Float> {
        SIMD3(try cursor.float(), try cursor.float(), try cursor.float())
    }

    private static func readASCII(_ bytes: [UInt8], limits: ModelPreviewLimits, into source: inout ModelMeshSource) throws {
        var cursor = ByteCursor(bytes)
        var normal = SIMD3<Float>.zero
        var triangle: [SIMD3<Float>] = []
        let facet = ByteCursor.key("facet"), vertex = ByteCursor.key("vertex"), end = ByteCursor.key("endfacet")
        while let line = cursor.line() {
            var words = ByteCursor(bytes, offset: line.lowerBound)
            guard let keyword = words.word(in: line.upperBound).map(words.key) else { continue }
            if keyword == facet {
                _ = words.word(in: line.upperBound)
                normal = vector(&words, in: line.upperBound) ?? .zero
                triangle.removeAll(keepingCapacity: true)
            } else if keyword == vertex {
                guard let point = vector(&words, in: line.upperBound) else { throw ModelReaderError.malformed }
                guard triangle.count < 3 else { throw ModelReaderError.malformed }
                triangle.append(point)
            } else if keyword == end {
                guard triangle.count == 3 else { throw ModelReaderError.malformed }
                guard source.vertexCount / 3 < limits.maxTriangles, source.vertexCount <= limits.maxVertices - 3 else {
                    throw ModelReaderError.tooComplex
                }
                append(triangle[0], triangle[1], triangle[2], normal: normal, to: &source)
                triangle.removeAll(keepingCapacity: true)
            }
        }
    }

    private static func vector(_ words: inout ByteCursor, in limit: Int) -> SIMD3<Float>? {
        var result = SIMD3<Float>.zero
        for axis in 0 ..< 3 {
            guard let value = words.float(in: limit) else { return nil }
            result[axis] = value
        }
        return result
    }
}

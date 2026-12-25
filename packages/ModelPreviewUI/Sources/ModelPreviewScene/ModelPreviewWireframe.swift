import LoomModelPayload

extension ModelPreviewPayload {
    func wireframe(halfWidth: Float, mostTriangles: Int = 100_000) -> ModelPreviewPayload {
        let step = max(1, (meshes.reduce(0) { $0 + $1.triangleCount } + mostTriangles - 1) / mostTriangles)
        var wire = self
        wire.meshes = meshes.map { $0.wireframe(every: step, halfWidth: halfWidth) }.filter { !$0.indices.isEmpty }
        return wire
    }
}

private extension ModelPreviewPayload.Mesh {
    func wireframe(every step: Int, halfWidth: Float) -> Self {
        var wire = Self(positions: [], normals: [], texcoords: [], indices: [], material: material)
        let hasNormals = normals.count == positions.count, hasTexcoords = texcoords.count == vertexCount * 2
        func length(_ v: SIMD3<Float>) -> Float { (v * v).sum().squareRoot() }
        for start in stride(from: 0, to: indices.count - 2, by: 3 * step) {
            let corners = SIMD3(Int(indices[start]), Int(indices[start + 1]), Int(indices[start + 2]))
            guard corners.max() < vertexCount else { continue }
            func mixed(_ values: [Float], _ width: Int, _ part: Int, _ weights: SIMD3<Float>) -> Float {
                (SIMD3(values[corners.x * width + part], values[corners.y * width + part], values[corners.z * width + part]) * weights).sum()
            }
            func corner(_ weights: SIMD3<Float>) -> SIMD3<Float> { SIMD3(mixed(positions, 3, 0, weights), mixed(positions, 3, 1, weights), mixed(positions, 3, 2, weights)) }
            let a = corner([1, 0, 0]), ab = corner([0, 1, 0]) - a, ac = corner([0, 0, 1]) - a
            let sides = SIMD3(length(ac - ab), length(ac), length(ab)), around = sides.sum()
            let area = length(SIMD3(ab.y * ac.z - ab.z * ac.y, ab.z * ac.x - ab.x * ac.z, ab.x * ac.y - ab.y * ac.x))
            guard area > 0, around.isFinite else { continue }
            let share = min(0.45, halfWidth * around / area), first = UInt32(wire.positions.count / 3)
            for inset in [0, share] {
                for index in 0 ..< 3 {
                    var weights = sides / around * inset
                    weights[index] += 1 - inset
                    for part in 0 ..< 3 { wire.positions.append(mixed(positions, 3, part, weights)) }
                    if hasNormals { for part in 0 ..< 3 { wire.normals.append(mixed(normals, 3, part, weights)) } }
                    if hasTexcoords { for part in 0 ..< 2 { wire.texcoords.append(mixed(texcoords, 2, part, weights)) } }
                }
            }
            wire.indices += [0, 1, 4, 0, 4, 3, 1, 2, 5, 1, 5, 4, 2, 0, 3, 2, 3, 5].map { first + $0 }
        }
        return wire
    }
}

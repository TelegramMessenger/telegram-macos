import LoomModelPayload
import TelegramRust

extension ModelPreviewPayload {
    func wireframe(halfWidth: Float, mostTriangles: Int = 100_000) -> ModelPreviewPayload {
        var wire = self
        wire.meshes = []
        guard mostTriangles > 0, !meshes.isEmpty else { return wire }
        var input: [UInt32] = [halfWidth.bitPattern, UInt32(mostTriangles), UInt32(meshes.count)]
        for mesh in meshes {
            input += [UInt32(bitPattern: mesh.material), UInt32(mesh.positions.count), UInt32(mesh.normals.count), UInt32(mesh.texcoords.count), UInt32(mesh.indices.count)]
            input.append(contentsOf: mesh.positions.map(\.bitPattern))
            input.append(contentsOf: mesh.normals.map(\.bitPattern))
            input.append(contentsOf: mesh.texcoords.map(\.bitPattern))
            input.append(contentsOf: mesh.indices)
        }
        let answer = telegram_model_wireframe_build(0, input, input.count * 4)
        guard let id = answer.object else { return wire }
        defer { _ = loom_bridge_free(id) }
        guard answer.length > 0 else { return wire }
        var meta = [UInt32](repeating: 0, count: answer.length * 5)
        let none: [UInt8] = []
        guard telegram_model_wireframe_meta(id, none, 0, &meta, meta.count * 4) == TELEGRAM_RUST_DONE else { return wire }
        func floats(_ m: Int, _ part: UInt32, _ count: Int) -> [Float] {
            var out = [Float](repeating: 0, count: count)
            if count > 0 { _ = telegram_model_wireframe_part(id, [UInt32(m), part], 8, &out, count * 4) }
            return out
        }
        wire.meshes = (0 ..< answer.length).map { m in
            let b = m * 5
            var indices = [UInt32](repeating: 0, count: Int(meta[b + 4]))
            if !indices.isEmpty { _ = telegram_model_wireframe_part(id, [UInt32(m), 3], 8, &indices, indices.count * 4) }
            return Mesh(positions: floats(m, 0, Int(meta[b + 1])), normals: floats(m, 1, Int(meta[b + 2])),
                        texcoords: floats(m, 2, Int(meta[b + 3])), indices: indices, material: Int32(bitPattern: meta[b]))
        }
        return wire
    }
}

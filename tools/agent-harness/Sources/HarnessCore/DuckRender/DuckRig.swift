import Compression
import Foundation
import simd

struct DuckRigMesh {
    struct Submesh {
        let material: String
        let start: Int
        let count: Int
    }

    let vertices: Int
    let indexCount: Int
    let wide: Bool
    let submeshes: [Submesh]
    let keys: [String]
    let positions: Int
    let normals: Int
    let deltas: Int
    let normalDeltas: Int
    let index: Int

    var vertexBytes: Int {
        return vertices * 6
    }

    var deltaBytes: Int {
        return keys.count * vertices * 6
    }

    var indexBytes: Int {
        return indexCount * (wide ? 4 : 2)
    }
}

struct DuckRigPart {
    let object: String
    let mesh: Int
    let matrices: Int
    let weights: Int
}

struct DuckRigPose {
    let name: String
    let projection: simd_float4x4
    let parts: [DuckRigPart]
}

final class DuckRig {
    static let fileName = "duck.rig"
    static let maximumBytes = 64 * 1024 * 1024

    let samples: Int
    let meshes: [DuckRigMesh]
    let poses: [DuckRigPose]
    private let blob: Data

    private init(samples: Int, meshes: [DuckRigMesh], poses: [DuckRigPose], blob: Data) {
        self.samples = samples
        self.meshes = meshes
        self.poses = poses
        self.blob = blob
    }

    static func url(in app: URL) -> URL {
        return app.appendingPathComponent("Contents/Resources/Duck/\(fileName).xz")
    }

    static func load(contentsOf url: URL) -> DuckRig? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path), let size = attributes[.size] as? NSNumber, size.intValue > 0, size.intValue <= maximumBytes, let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return nil
        }
        if url.pathExtension == "xz" {
            return inflate(data).flatMap(parse)
        }
        return parse(data)
    }

    static func inflate(_ data: Data) -> Data? {
        guard !data.isEmpty else {
            return nil
        }
        var capacity = max(data.count * 8, 1 << 20)
        while capacity <= maximumBytes {
            var output = Data(count: capacity)
            let written = output.withUnsafeMutableBytes { destination -> Int in
                data.withUnsafeBytes { source -> Int in
                    guard let to = destination.bindMemory(to: UInt8.self).baseAddress, let from = source.bindMemory(to: UInt8.self).baseAddress else {
                        return 0
                    }
                    return compression_decode_buffer(to, capacity, from, data.count, nil, COMPRESSION_LZMA)
                }
            }
            if written == 0 {
                return nil
            }
            if written < capacity {
                output.count = written
                return output
            }
            capacity *= 2
        }
        return nil
    }

    static func parse(_ data: Data) -> DuckRig? {
        guard data.count > 8, data.prefix(4) == Data("DUCK".utf8) else {
            return nil
        }
        let length = data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self))) }
        guard length > 0, 8 + length <= data.count, let object = try? JSONSerialization.jsonObject(with: data.subdata(in: 8 ..< 8 + length)) as? [String: Any] else {
            return nil
        }
        var start = 8 + length
        while start % 16 != 0 {
            start += 1
        }
        guard start <= data.count else {
            return nil
        }
        let blob = data.subdata(in: start ..< data.count)
        guard object["version"] as? Int == 1, let samples = object["samples"] as? Int, samples > 0, samples < 10_000, let meshList = object["meshes"] as? [[String: Any]], let poseList = object["poses"] as? [[String: Any]] else {
            return nil
        }
        func fits(_ offset: Int, _ bytes: Int) -> Bool {
            return offset >= 0 && bytes >= 0 && offset <= blob.count && bytes <= blob.count - offset
        }
        var meshes: [DuckRigMesh] = []
        for item in meshList {
            guard let vertices = item["vertices"] as? Int, vertices > 0, vertices < 1 << 20, let indices = item["indices"] as? Int, indices > 0, indices % 3 == 0, indices < 1 << 22, let keys = item["keys"] as? [String], keys.count < 64, let positions = item["positions"] as? Int, let normals = item["normals"] as? Int, let index = item["index"] as? Int, let submeshList = item["submeshes"] as? [[String: Any]] else {
                return nil
            }
            let wide = item["wide"] as? Bool ?? false
            let deltas = item["deltas"] as? Int ?? -1
            let normalDeltas = item["normalDeltas"] as? Int ?? -1
            var submeshes: [DuckRigMesh.Submesh] = []
            for submesh in submeshList {
                guard let material = submesh["material"] as? String, let first = submesh["start"] as? Int, let count = submesh["count"] as? Int, first >= 0, count > 0, first <= indices, count <= indices - first, count % 3 == 0 else {
                    return nil
                }
                guard (index + first * (wide ? 4 : 2)) % 4 == 0 else {
                    return nil
                }
                submeshes.append(DuckRigMesh.Submesh(material: material, start: first, count: count))
            }
            guard [positions, normals, index].allSatisfy({ $0 >= 0 && $0 % 2 == 0 }), keys.isEmpty || (deltas >= 0 && normalDeltas >= 0 && deltas % 2 == 0 && normalDeltas % 2 == 0) else {
                return nil
            }
            let mesh = DuckRigMesh(vertices: vertices, indexCount: indices, wide: wide, submeshes: submeshes, keys: keys, positions: positions, normals: normals, deltas: deltas, normalDeltas: normalDeltas, index: index)
            guard fits(positions, mesh.vertexBytes), fits(normals, mesh.vertexBytes), fits(index, mesh.indexBytes), keys.isEmpty || (fits(deltas, mesh.deltaBytes) && fits(normalDeltas, mesh.deltaBytes)) else {
                return nil
            }
            let inRange = blob.withUnsafeBytes { raw -> Bool in
                for i in 0 ..< indices {
                    let value = wide ? Int(raw.loadUnaligned(fromByteOffset: index + i * 4, as: UInt32.self)) : Int(raw.loadUnaligned(fromByteOffset: index + i * 2, as: UInt16.self))
                    if value >= vertices {
                        return false
                    }
                }
                return true
            }
            guard inRange else {
                return nil
            }
            meshes.append(mesh)
        }
        var poses: [DuckRigPose] = []
        for item in poseList {
            guard let name = item["name"] as? String, let projection = item["projection"] as? [Double], projection.count == 16, projection.allSatisfy(\.isFinite), let partList = item["parts"] as? [[String: Any]] else {
                return nil
            }
            var parts: [DuckRigPart] = []
            for part in partList {
                guard let object = part["object"] as? String, let mesh = part["mesh"] as? Int, meshes.indices.contains(mesh), let matrices = part["matrices"] as? Int, fits(matrices, samples * 12 * 2) else {
                    return nil
                }
                let weights = part["weights"] as? Int ?? -1
                let keyCount = meshes[mesh].keys.count
                guard keyCount == 0 || fits(weights, samples * keyCount * 4) else {
                    return nil
                }
                parts.append(DuckRigPart(object: object, mesh: mesh, matrices: matrices, weights: keyCount == 0 ? -1 : weights))
            }
            let rows = (0 ..< 4).map { row in SIMD4<Float>((0 ..< 4).map { Float(projection[row * 4 + $0]) }) }
            poses.append(DuckRigPose(name: name, projection: simd_float4x4(rows: rows), parts: parts))
        }
        guard !meshes.isEmpty, !poses.isEmpty else {
            return nil
        }
        return DuckRig(samples: samples, meshes: meshes, poses: poses, blob: blob)
    }

    func pose(named name: String) -> Int? {
        return poses.firstIndex { $0.name == name }
    }

    func bytes<T>(_ offset: Int, _ count: Int, _ body: (UnsafeRawBufferPointer) -> T) -> T {
        return blob.withUnsafeBytes { raw in
            body(UnsafeRawBufferPointer(rebasing: raw[offset ..< offset + count]))
        }
    }

    func matrix(_ part: DuckRigPart, at sample: Double) -> simd_float4x4 {
        let clamped = min(max(sample, 0), Double(samples - 1))
        let low = Int(clamped.rounded(.down))
        let high = min(low + 1, samples - 1)
        let t = Float(clamped - Double(low))
        let a = row(part, low)
        let b = row(part, high)
        var values = [Float](repeating: 0, count: 12)
        for i in 0 ..< 12 {
            values[i] = a[i] + (b[i] - a[i]) * t
        }
        return simd_float4x4(rows: [
            SIMD4<Float>(values[0], values[1], values[2], values[3]),
            SIMD4<Float>(values[4], values[5], values[6], values[7]),
            SIMD4<Float>(values[8], values[9], values[10], values[11]),
            SIMD4<Float>(0, 0, 0, 1),
        ])
    }

    private func row(_ part: DuckRigPart, _ sample: Int) -> [Float] {
        return blob.withUnsafeBytes { raw in
            (0 ..< 12).map { DuckRig.half(raw.loadUnaligned(fromByteOffset: part.matrices + (sample * 12 + $0) * 2, as: UInt16.self)) }
        }
    }

    func weights(_ part: DuckRigPart, at sample: Double, into output: inout [Float]) {
        let count = meshes[part.mesh].keys.count
        output = [Float](repeating: 0, count: count)
        guard count > 0, part.weights >= 0 else {
            return
        }
        let clamped = min(max(sample, 0), Double(samples - 1))
        let low = Int(clamped.rounded(.down))
        let high = min(low + 1, samples - 1)
        let t = Float(clamped - Double(low))
        blob.withUnsafeBytes { raw in
            for k in 0 ..< count {
                let a = raw.loadUnaligned(fromByteOffset: part.weights + (low * count + k) * 4, as: Float.self)
                let b = raw.loadUnaligned(fromByteOffset: part.weights + (high * count + k) * 4, as: Float.self)
                output[k] = a.isFinite && b.isFinite ? a + (b - a) * t : 0
            }
        }
    }

    static func half(_ bits: UInt16) -> Float {
        let sign: UInt32 = UInt32(bits & 0x8000) << 16
        let exponent = Int((bits >> 10) & 0x1f)
        let mantissa = UInt32(bits & 0x3ff)
        if exponent == 0 {
            let value = Float(mantissa) / 1024 / 16384
            return sign == 0 ? value : -value
        }
        if exponent == 31 {
            return 0
        }
        return Float(bitPattern: sign | UInt32(exponent - 15 + 127) << 23 | mantissa << 13)
    }
}

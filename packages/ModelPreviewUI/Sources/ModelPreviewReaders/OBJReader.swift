import Foundation
import LoomModelPayload

enum OBJReader {
    private static let maxMaterialFileBytes = 1 << 20
    private static let maxLibraries = 16
    private static let maxGroups = 16_384

    private struct MaterialDefinition {
        var color = SIMD3<Float>(1, 1, 1)
        var texture: String?
        var roughness: Float = 0.9
    }

    static func read(_ bytes: [UInt8], into assembly: inout ModelAssembly) throws {
        let limits = assembly.limits
        var cursor = ByteCursor(bytes)
        var source = ModelMeshSource()
        var definitions: [String: MaterialDefinition] = [:]
        var libraries = 0
        var groups: [(material: String?, corners: [ModelCorner])] = [(nil, [])]
        var groupIndices: [String: Int] = [:]
        var group = 0
        var cornerCount = 0
        var face: [ModelCorner] = []

        while let line = logicalLine(&cursor) {
            var words = ByteCursor(line)
            guard let keyword = words.word() else { continue }
            if words.matches(keyword, "v") {
                guard source.vertexCount < limits.maxVertices else { throw ModelReaderError.tooComplex }
                append(3, from: &words, to: &source.positions)
            } else if words.matches(keyword, "vn") {
                guard source.normals.count / 3 < limits.maxTriangles * 3 else { throw ModelReaderError.tooComplex }
                append(3, from: &words, to: &source.normals)
            } else if words.matches(keyword, "vt") {
                guard source.texcoords.count / 2 < limits.maxTriangles * 3 else { throw ModelReaderError.tooComplex }
                append(2, from: &words, to: &source.texcoords)
            } else if words.matches(keyword, "f") {
                face.removeAll(keepingCapacity: true)
                while let word = words.word() {
                    guard face.count < limits.maxTriangles * 3 else { throw ModelReaderError.tooComplex }
                    guard let corner = corner(words.bytes[word], source: source) else { throw ModelReaderError.malformed }
                    face.append(corner)
                }
                guard face.count >= 3 else { continue }
                cornerCount += (face.count - 2) * 3
                guard cornerCount <= limits.maxTriangles * 3 else { throw ModelReaderError.tooComplex }
                let points = face.map { corner -> SIMD3<Float> in
                    let index = Int(corner.position)
                    guard index < source.vertexCount else { return .zero }
                    return SIMD3(source.positions[index * 3], source.positions[index * 3 + 1], source.positions[index * 3 + 2])
                }
                for (a, b, c) in PolygonTriangulation.corners(points) {
                    groups[group].corners.append(face[a])
                    groups[group].corners.append(face[b])
                    groups[group].corners.append(face[c])
                }
            } else if words.matches(keyword, "usemtl") {
                let name = rest(words)
                if let existing = groupIndices[name] {
                    group = existing
                } else {
                    guard groups.count < maxGroups else { throw ModelReaderError.tooComplex }
                    group = groups.count
                    groupIndices[name] = group
                    groups.append((name, []))
                }
            } else if words.matches(keyword, "mtllib") {
                libraries += 1
                guard libraries <= maxLibraries else { continue }
                if let data = assembly.resources.file(rest(words), maxMaterialFileBytes), data.count <= maxMaterialFileBytes {
                    materials([UInt8](data), limit: limits.maxMaterials, into: &definitions)
                }
            }
        }

        fillMissingTexcoords(&source, groups: &groups)
        var texcoords = source.texcoords
        for index in stride(from: 1, to: texcoords.count, by: 2) {
            texcoords[index] = 1 - texcoords[index]
        }
        source.texcoords = texcoords
        if groups.contains(where: { $0.corners.contains { $0.normal == ModelCorner.absent } }) {
            var corners = groups.flatMap(\.corners)
            var generated = source
            CreaseNormals.generate(&generated, corners: &corners)
            var start = 0
            let offset = UInt32(clamping: source.normals.count / 3)
            for index in groups.indices {
                for corner in groups[index].corners.indices {
                    if groups[index].corners[corner].normal == ModelCorner.absent, corners[start].normal != ModelCorner.absent {
                        groups[index].corners[corner].normal = offset + corners[start].normal
                    }
                    start += 1
                }
            }
            source.normals += generated.normals
        }

        for (name, corners) in groups where !corners.isEmpty {
            var material: Int32
            if let name, let definition = definitions[name] {
                material = try assembly.material("m" + name) { assembly in
                    var texture: Int32 = -1
                    if let path = definition.texture {
                        let resources = assembly.resources
                        texture = assembly.texture(path) { resources.file(path, Int(clamping: limits.maxFileSize)) }
                    }
                    let color = texture >= 0 ? SIMD3<Float>(1, 1, 1) : ModelColor.fromGamma24(definition.color)
                    return ModelPreviewPayload.Material(color: SIMD4(color.x, color.y, color.z, 1), metalness: 0, roughness: definition.roughness,
                                                        texture: texture, lighting: .physicallyBased, isDoubleSided: false)
                }
            } else {
                material = try assembly.defaultMaterial()
            }
            try assembly.add(source, corners: corners, material: material)
        }
    }

    private static func fillMissingTexcoords(_ source: inout ModelMeshSource, groups: inout [(material: String?, corners: [ModelCorner])]) {
        let count = source.texcoords.count / 2
        guard count > 0, groups.contains(where: { $0.corners.contains { $0.texcoord == ModelCorner.absent } }) else { return }
        for group in groups.indices {
            for corner in groups[group].corners.indices where groups[group].corners[corner].texcoord == ModelCorner.absent {
                groups[group].corners[corner].texcoord = UInt32(clamping: count)
            }
        }
        source.texcoords += [0, 0]
    }

    private static func logicalLine(_ cursor: inout ByteCursor) -> [UInt8]? {
        guard let first = cursor.line() else { return nil }
        var result = Array(cursor.bytes[first])
        while result.last == UInt8(ascii: "\\"), let next = cursor.line() {
            result[result.count - 1] = 32
            result.append(contentsOf: cursor.bytes[next])
        }
        if let comment = result.firstIndex(of: UInt8(ascii: "#")) {
            result.removeSubrange(comment...)
        }
        return result
    }

    private static func rest(_ words: ByteCursor) -> String {
        words.text(words.offset ..< words.bytes.count).trimmingCharacters(in: .whitespaces)
    }

    private static func number(_ words: inout ByteCursor) -> Float? {
        words.word().flatMap { Float(words.text($0)) }
    }

    private static func append(_ count: Int, from words: inout ByteCursor, to values: inout [Float]) {
        for _ in 0 ..< count {
            values.append(number(&words) ?? 0)
        }
    }

    private static func corner(_ word: ArraySlice<UInt8>, source: ModelMeshSource) -> ModelCorner? {
        let parts = word.split(separator: UInt8(ascii: "/"), maxSplits: 2, omittingEmptySubsequences: false)
        func index(_ part: Int, count: Int) -> UInt32? {
            guard part < parts.count, !parts[part].isEmpty, let value = Int(String(decoding: parts[part], as: UTF8.self)) else { return nil }
            let resolved = value < 0 ? count + value : value - 1
            return value != 0 && resolved >= 0 ? UInt32(exactly: resolved) : nil
        }
        guard let position = index(0, count: source.vertexCount) else { return nil }
        return ModelCorner(position: position,
                           normal: index(2, count: source.normals.count / 3) ?? ModelCorner.absent,
                           texcoord: index(1, count: source.texcoords.count / 2) ?? ModelCorner.absent)
    }

    private static func materials(_ bytes: [UInt8], limit: Int, into definitions: inout [String: MaterialDefinition]) {
        var cursor = ByteCursor(bytes)
        var name: String?
        while let line = logicalLine(&cursor) {
            var words = ByteCursor(line)
            guard let keyword = words.word() else { continue }
            let key = words.text(keyword)
            if key == "newmtl" {
                name = rest(words)
                if definitions.count >= limit {
                    name = nil
                } else if let name {
                    definitions[name] = MaterialDefinition()
                }
                continue
            }
            guard let name, var definition = definitions[name] else { continue }
            switch key {
            case "Kd":
                if let red = number(&words) {
                    let green = number(&words) ?? red
                    definition.color = SIMD3(unit(red), unit(green), unit(number(&words) ?? red))
                }
            case "map_Kd":
                var path: String?
                while let word = words.word() {
                    path = words.text(word)
                }
                definition.texture = path
            case "roughness":
                if let value = number(&words), number(&words) != nil, number(&words) != nil {
                    definition.roughness = unit(value)
                }
            default: continue
            }
            definitions[name] = definition
        }
    }

    private static func unit(_ value: Float) -> Float {
        value.isFinite ? min(max(value, 0), 1) : 1
    }
}

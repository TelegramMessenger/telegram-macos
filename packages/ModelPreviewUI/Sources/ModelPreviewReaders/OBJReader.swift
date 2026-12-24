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
        var points: [SIMD3<Float>] = []

        let vertex = ByteCursor.key("v"), normal = ByteCursor.key("vn"), texcoord = ByteCursor.key("vt"), polygon = ByteCursor.key("f")
        let useMaterial = ByteCursor.key("usemtl"), library = ByteCursor.key("mtllib")
        while var words = logicalLine(&cursor) {
            guard let keyword = words.word().map(words.key) else { continue }
            if keyword == vertex {
                guard source.vertexCount < limits.maxVertices else { throw ModelReaderError.tooComplex }
                append(3, from: &words, to: &source.positions)
            } else if keyword == normal {
                guard source.normals.count / 3 < limits.maxTriangles * 3 else { throw ModelReaderError.tooComplex }
                append(3, from: &words, to: &source.normals)
            } else if keyword == texcoord {
                guard source.texcoords.count / 2 < limits.maxTriangles * 3 else { throw ModelReaderError.tooComplex }
                append(2, from: &words, to: &source.texcoords)
            } else if keyword == polygon {
                face.removeAll(keepingCapacity: true)
                while let word = words.word() {
                    guard face.count < limits.maxTriangles * 3 else { throw ModelReaderError.tooComplex }
                    guard let corner = corner(word, of: words, source: source) else { throw ModelReaderError.malformed }
                    face.append(corner)
                }
                guard face.count >= 3 else { continue }
                cornerCount += (face.count - 2) * 3
                guard cornerCount <= limits.maxTriangles * 3 else { throw ModelReaderError.tooComplex }
                points.removeAll(keepingCapacity: true)
                for corner in face {
                    let index = Int(corner.position)
                    points.append(index < source.vertexCount ? source.point(index) : .zero)
                }
                PolygonTriangulation.triangles(points) { a, b, c in
                    groups[group].corners.append(face[a])
                    groups[group].corners.append(face[b])
                    groups[group].corners.append(face[c])
                }
            } else if keyword == useMaterial {
                let name = rest(words)
                if let existing = groupIndices[name] {
                    group = existing
                } else {
                    guard groups.count < maxGroups else { throw ModelReaderError.tooComplex }
                    group = groups.count
                    groupIndices[name] = group
                    groups.append((name, []))
                }
            } else if keyword == library {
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

    private static func logicalLine(_ cursor: inout ByteCursor) -> ByteCursor? {
        var comment: Int?
        guard let first = cursor.line(comment: &comment) else { return nil }
        guard first.isEmpty || cursor.bytes[first.upperBound - 1] != UInt8(ascii: "\\") else { return joinedLine(first, &cursor) }
        return ByteCursor(cursor.bytes, in: first.lowerBound ..< (comment ?? first.upperBound))
    }

    private static func joinedLine(_ first: Range<Int>, _ cursor: inout ByteCursor) -> ByteCursor {
        var result = Array(cursor.bytes[first])
        while result.last == UInt8(ascii: "\\"), let next = cursor.line() {
            result[result.count - 1] = 32
            result.append(contentsOf: cursor.bytes[next])
        }
        if let comment = result.firstIndex(of: UInt8(ascii: "#")) {
            result.removeSubrange(comment...)
        }
        return ByteCursor(result)
    }

    private static func rest(_ words: ByteCursor) -> String {
        words.text(words.offset ..< words.end).trimmingCharacters(in: .whitespaces)
    }

    private static func number(_ words: inout ByteCursor) -> Float? {
        words.float(in: words.end)
    }

    private static func append(_ count: Int, from words: inout ByteCursor, to values: inout [Float]) {
        for _ in 0 ..< count {
            values.append(number(&words) ?? 0)
        }
    }

    private static func corner(_ word: Range<Int>, of words: ByteCursor, source: ModelMeshSource) -> ModelCorner? {
        let slash = UInt8(ascii: "/")
        let first = words.bytes[word].firstIndex(of: slash) ?? word.upperBound, middle = min(first + 1, word.upperBound) ..< word.upperBound
        let second = words.bytes[middle].firstIndex(of: slash) ?? word.upperBound
        func index(_ part: Range<Int>, count: Int) -> UInt32? {
            guard !part.isEmpty, let value = words.integer(part) else { return nil }
            let resolved = value < 0 ? count + value : value - 1
            return value != 0 && resolved >= 0 ? UInt32(exactly: resolved) : nil
        }
        guard let position = index(word.lowerBound ..< first, count: source.vertexCount) else { return nil }
        return ModelCorner(position: position,
                           normal: index(min(second + 1, word.upperBound) ..< word.upperBound, count: source.normals.count / 3) ?? ModelCorner.absent,
                           texcoord: index(middle.lowerBound ..< second, count: source.texcoords.count / 2) ?? ModelCorner.absent)
    }

    private static func materials(_ bytes: [UInt8], limit: Int, into definitions: inout [String: MaterialDefinition]) {
        var cursor = ByteCursor(bytes)
        var name: String?
        while var words = logicalLine(&cursor) {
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

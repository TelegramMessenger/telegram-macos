import LoomModelPayload

enum PLYReader {
    private enum Scalar {
        case int8, uint8, int16, uint16, int32, uint32, float32, float64

        init?(_ name: String) {
            switch name {
            case "char", "int8": self = .int8
            case "uchar", "uint8": self = .uint8
            case "short", "int16": self = .int16
            case "ushort", "uint16": self = .uint16
            case "int", "int32": self = .int32
            case "uint", "uint32": self = .uint32
            case "float", "float32": self = .float32
            case "double", "float64": self = .float64
            default: return nil
            }
        }

        var width: Int {
            switch self {
            case .int8, .uint8: return 1
            case .int16, .uint16: return 2
            case .int32, .uint32, .float32: return 4
            case .float64: return 8
            }
        }
    }

    private struct Property {
        let name: String
        let type: Scalar
        let countType: Scalar?
    }

    private struct Element {
        let name: String
        let count: Int
        var properties: [Property] = []
    }

    private enum Encoding {
        case ascii, littleEndian, bigEndian
    }

    private static let maxElements = 16
    private static let maxProperties = 64

    private struct Body {
        var cursor: ByteCursor
        let encoding: Encoding

        mutating func value(_ type: Scalar) throws -> Double {
            if encoding == .ascii {
                guard let value = cursor.double(in: cursor.end) else { throw ModelReaderError.malformed }
                return value
            }
            if encoding == .littleEndian, type == .float32 { return Double(try cursor.float()) }
            if encoding == .littleEndian, type == .int32 { return Double(Int32(bitPattern: try cursor.u32())) }
            if type == .uint8 { return Double(try cursor.u8()) }
            let raw = try cursor.unsigned(type.width, bigEndian: encoding == .bigEndian)
            switch type {
            case .int8: return Double(Int8(truncatingIfNeeded: raw))
            case .uint8, .uint16, .uint32: return Double(raw)
            case .int16: return Double(Int16(truncatingIfNeeded: raw))
            case .int32: return Double(Int32(truncatingIfNeeded: raw))
            case .float32: return Double(Float(bitPattern: UInt32(truncatingIfNeeded: raw)))
            case .float64: return Double(bitPattern: raw)
            }
        }

        mutating func listCount(_ type: Scalar) throws -> Int {
            let value = try value(type)
            guard value >= 0, value <= Double(cursor.remaining), let count = Int(exactly: value) else {
                throw ModelReaderError.malformed
            }
            return count
        }
    }

    static func read(_ bytes: [UInt8], into assembly: inout ModelAssembly) throws {
        var cursor = ByteCursor(bytes)
        let (encoding, elements) = try header(&cursor)
        var body = Body(cursor: cursor, encoding: encoding)
        var source = ModelMeshSource()
        var corners: [ModelCorner] = []
        var points: [SIMD3<Float>] = []
        for element in elements {
            guard element.count <= body.cursor.remaining, element.count == 0 || !element.properties.isEmpty else {
                throw ModelReaderError.malformed
            }
            switch element.name {
            case "vertex":
                try vertices(element, &body, limits: assembly.limits, into: &source)
            case "face":
                try faces(element, &body, names: ["vertex_indices", "vertex_index"], limits: assembly.limits, into: &corners) { indices, corners in
                    points.removeAll(keepingCapacity: true)
                    for index in indices { points.append(index >= 0 && index < source.vertexCount ? source.point(index) : .zero) }
                    PolygonTriangulation.triangles(points) { a, b, c in
                        corners.append(corner(indices[a]))
                        corners.append(corner(indices[b]))
                        corners.append(corner(indices[c]))
                    }
                }
            case "tristrips":
                try faces(element, &body, names: ["vertex_indices", "vertex_index"], limits: assembly.limits, into: &corners) { indices, corners in
                    var start = 0
                    for index in indices.indices {
                        if indices[index] < 0 {
                            start = index + 1
                        } else if index - start >= 2 {
                            let odd = (index - start) % 2 == 1
                            corners.append(corner(indices[odd ? index - 1 : index - 2]))
                            corners.append(corner(indices[odd ? index - 2 : index - 1]))
                            corners.append(corner(indices[index]))
                        }
                    }
                }
            default:
                try skip(element, &body)
            }
        }
        if source.normals.isEmpty {
            CreaseNormals.generate(&source, corners: &corners)
        }
        try assembly.add(source, corners: corners, material: try assembly.defaultMaterial())
    }

    private static func corner(_ index: Int) -> ModelCorner {
        let value = UInt32(exactly: index) ?? ModelCorner.absent
        return ModelCorner(position: value, normal: value)
    }

    private static func header(_ cursor: inout ByteCursor) throws -> (Encoding, [Element]) {
        var encoding: Encoding?
        var elements: [Element] = []
        var first = true
        while let line = cursor.line() {
            var words: [String] = []
            var scanner = ByteCursor(cursor.bytes, offset: line.lowerBound)
            while words.count < 6, let word = scanner.word(in: line.upperBound) {
                words.append(scanner.text(word))
            }
            if first {
                guard words == ["ply"] else { throw ModelReaderError.malformed }
                first = false
                continue
            }
            switch words.first {
            case "format" where words.count >= 2:
                switch words[1] {
                case "ascii": encoding = .ascii
                case "binary_little_endian": encoding = .littleEndian
                case "binary_big_endian": encoding = .bigEndian
                default: throw ModelReaderError.malformed
                }
            case "element" where words.count >= 3:
                guard elements.count < maxElements, let count = Int(words[2]), count >= 0 else { throw ModelReaderError.malformed }
                elements.append(Element(name: words[1], count: count))
            case "property" where words.count >= 3:
                guard !elements.isEmpty, elements[elements.count - 1].properties.count < maxProperties else {
                    throw ModelReaderError.malformed
                }
                let property: Property
                if words[1] == "list" {
                    guard words.count >= 5, let countType = Scalar(words[2]), let type = Scalar(words[3]) else {
                        throw ModelReaderError.malformed
                    }
                    property = Property(name: words[4], type: type, countType: countType)
                } else {
                    guard let type = Scalar(words[1]) else { throw ModelReaderError.malformed }
                    property = Property(name: words[2], type: type, countType: nil)
                }
                elements[elements.count - 1].properties.append(property)
            case "end_header":
                guard let encoding else { throw ModelReaderError.malformed }
                return (encoding, elements)
            default:
                continue
            }
        }
        throw ModelReaderError.malformed
    }

    private static func vertices(_ element: Element, _ body: inout Body, limits: ModelPreviewLimits, into source: inout ModelMeshSource) throws {
        guard element.count <= limits.maxVertices else { throw ModelReaderError.tooComplex }
        var slots: [Int] = []
        var present = [Bool](repeating: false, count: 6)
        for property in element.properties {
            let slot: Int
            switch property.name {
            case "x": slot = 0
            case "y": slot = 1
            case "z": slot = 2
            case "nx": slot = 3
            case "ny": slot = 4
            case "nz": slot = 5
            default: slot = -1
            }
            slots.append(property.countType == nil ? slot : -1)
            if slot >= 0, property.countType == nil {
                present[slot] = true
            }
        }
        guard present[0], present[1], present[2] else { throw ModelReaderError.malformed }
        let hasNormals = present[3] && present[4] && present[5]
        var values = [Float](repeating: 0, count: 6)
        for _ in 0 ..< element.count {
            for (index, property) in element.properties.enumerated() {
                if let countType = property.countType {
                    for _ in 0 ..< (try body.listCount(countType)) {
                        _ = try body.value(property.type)
                    }
                    continue
                }
                let value = try body.value(property.type)
                if slots[index] >= 0 {
                    values[slots[index]] = Float(value)
                }
            }
            for slot in 0 ..< 3 { source.positions.append(values[slot]) }
            if hasNormals {
                for slot in 3 ..< 6 { source.normals.append(values[slot]) }
            }
        }
    }

    private static func faces(_ element: Element, _ body: inout Body, names: Set<String>, limits: ModelPreviewLimits,
                              into corners: inout [ModelCorner], emit: ([Int], inout [ModelCorner]) -> Void) throws {
        let limit = limits.maxTriangles * 3
        let properties = element.properties.map { (type: $0.type, countType: $0.countType, wanted: names.contains($0.name)) }
        var indices: [Int] = []
        for _ in 0 ..< element.count {
            for property in properties {
                guard let countType = property.countType else {
                    _ = try body.value(property.type)
                    continue
                }
                let count = try body.listCount(countType)
                let wanted = property.wanted
                guard !wanted || count <= limit else { throw ModelReaderError.tooComplex }
                indices.removeAll(keepingCapacity: true)
                for _ in 0 ..< count {
                    let value = try body.value(property.type)
                    if wanted {
                        indices.append(Int(exactly: value) ?? -1)
                    }
                }
                if wanted {
                    emit(indices, &corners)
                    guard corners.count <= limit else { throw ModelReaderError.tooComplex }
                }
            }
        }
    }

    private static func skip(_ element: Element, _ body: inout Body) throws {
        for _ in 0 ..< element.count {
            for property in element.properties {
                if let countType = property.countType {
                    for _ in 0 ..< (try body.listCount(countType)) {
                        _ = try body.value(property.type)
                    }
                } else {
                    _ = try body.value(property.type)
                }
            }
        }
    }
}

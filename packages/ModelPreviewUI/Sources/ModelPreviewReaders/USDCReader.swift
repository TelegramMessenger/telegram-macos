struct USDCReader {
    private enum Kind: UInt8 {
        case bool = 1, uchar, int, uint, int64, uint64, half, float, double, string, token, asset
        case matrix2d, matrix3d, matrix4d, quatd, quatf, quath
        case vec2d, vec2f, vec2h, vec2i, vec3d, vec3f, vec3h, vec3i, vec4d, vec4f, vec4h, vec4i
        case dictionary, tokenListOp, stringListOp, pathListOp, referenceListOp, intListOp, int64ListOp, uintListOp, uint64ListOp
        case pathVector, tokenVector, specifier, permission, variability, variantSelectionMap, timeSamples, payload
        case doubleVector, layerOffsetVector, stringVector, valueBlock, value, unregisteredValue, unregisteredValueListOp
        case payloadListOp, timeCode
    }

    private struct Representation: Hashable {
        let raw: UInt64

        var isArray: Bool { raw & (1 << 63) != 0 }
        var isInlined: Bool { raw & (1 << 62) != 0 }
        var isCompressed: Bool { raw & (1 << 61) != 0 }
        var kind: Kind? { Kind(rawValue: UInt8(truncatingIfNeeded: raw >> 48)) }
        var payload: UInt64 { raw & ((1 << 48) - 1) }
    }

    private struct PathEntry {
        var parent = -1
        var element = ""
        var isProperty = false
        var text = ""
        var isSet = false
    }

    private enum SpecType: Int64 {
        case attribute = 1, prim = 6, pseudoRoot = 7, relationship = 8, variant = 10
    }

    private static let magic = Array("PXR-USDC".utf8)
    private static let maxSections = 64
    private static let maxTokens = 1 << 20
    private static let maxTokenBytes = 32 << 20
    private static let maxEntries = 1 << 20
    private static let maxFieldsPerSpec = 256
    private static let minimumCompressedCount = 16

    private let bytes: [UInt8]
    private var minor: UInt8 = 0
    private var sections: [String: Range<Int>] = [:]
    private var tokens: [String] = []
    private var strings: [String] = []
    private var fields: [(name: String, value: Representation)] = []
    private var fieldSets: [Int64] = []
    private var paths: [PathEntry] = []
    private var budget = USDBudget.standard
    private var cache: [Representation: USDValue] = [:]
    private var layer = USDLayer()
    private var primIndices: [Int: Int] = [:]

    static func isCrate(_ bytes: [UInt8]) -> Bool {
        bytes.starts(with: magic)
    }

    static func layer(_ bytes: [UInt8]) throws -> USDLayer {
        var reader = USDCReader(bytes: bytes)
        try reader.read()
        return reader.layer
    }

    private init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    private mutating func read() throws {
        guard USDCReader.isCrate(bytes), bytes.count >= 88 else { throw ModelReaderError.malformed }
        guard bytes[8] == 0, bytes[9] >= 4 else { throw ModelReaderError.unsupportedFormat }
        minor = bytes[9]
        try readSections()
        try readTokens()
        try readStrings()
        try readFields()
        try readFieldSets()
        try readPaths()
        try readSpecs()
    }

    private func cursor(at offset: UInt64) throws -> ByteCursor {
        guard offset <= UInt64(bytes.count) else { throw ModelReaderError.malformed }
        return ByteCursor(bytes, offset: Int(offset))
    }

    private mutating func readSections() throws {
        var start = ByteCursor(bytes, offset: 16)
        var table = try cursor(at: try start.u64())
        let count = try table.count(atMost: USDCReader.maxSections)
        for _ in 0 ..< count {
            let name = bytes[try table.advance(16)].prefix { $0 != 0 }
            let offset = try table.u64()
            let size = try table.u64()
            guard offset <= UInt64(bytes.count), size <= UInt64(bytes.count) - offset else { throw ModelReaderError.malformed }
            sections[String(decoding: name, as: UTF8.self)] = Int(offset) ..< Int(offset + size)
        }
    }

    private func section(_ name: String) throws -> ByteCursor {
        guard let range = sections[name] else { throw ModelReaderError.malformed }
        return ByteCursor(bytes, offset: range.lowerBound)
    }

    private func block(_ cursor: inout ByteCursor) throws -> ArraySlice<UInt8> {
        let size = try cursor.u64()
        guard size <= UInt64(cursor.remaining) else { throw ModelReaderError.malformed }
        return bytes[try cursor.advance(Int(size))]
    }

    private func integers(_ cursor: inout ByteCursor, count: Int, wide: Bool = false) throws -> [Int64] {
        guard count > 0 else { return [] }
        return try USDCCompression.integers(try block(&cursor), count: count, wide: wide)
    }

    private mutating func readTokens() throws {
        var cursor = try section("TOKENS")
        let count = try cursor.count(atMost: USDCReader.maxTokens)
        let size = try cursor.count(atMost: USDCReader.maxTokenBytes)
        let data = try USDCCompression.decompress(try block(&cursor), maximumSize: size)
        tokens = data.split(separator: 0, maxSplits: count, omittingEmptySubsequences: false).prefix(count).map {
            String(decoding: $0.prefix(USDLayer.maxPathBytes * 4), as: UTF8.self)
        }
        guard tokens.count == count else { throw ModelReaderError.malformed }
    }

    private func token(_ index: UInt64) throws -> String {
        guard index < UInt64(tokens.count) else { throw ModelReaderError.malformed }
        return tokens[Int(index)]
    }

    private func string(_ index: UInt64) throws -> String {
        guard index < UInt64(strings.count) else { throw ModelReaderError.malformed }
        return strings[Int(index)]
    }

    private func path(_ index: UInt64) throws -> String {
        guard index < UInt64(paths.count) else { throw ModelReaderError.malformed }
        return paths[Int(index)].text
    }

    private mutating func readStrings() throws {
        var cursor = try section("STRINGS")
        let count = try cursor.count(atMost: USDCReader.maxEntries)
        for _ in 0 ..< count {
            strings.append(try token(UInt64(try cursor.u32())))
        }
    }

    private mutating func readFields() throws {
        var cursor = try section("FIELDS")
        let count = try cursor.count(atMost: USDCReader.maxEntries)
        let names = try integers(&cursor, count: count)
        let data = try USDCCompression.decompress(try block(&cursor), maximumSize: count * 8)
        var values = ByteCursor(data)
        for name in names {
            fields.append((try token(UInt64(bitPattern: name)), Representation(raw: try values.u64())))
        }
    }

    private mutating func readFieldSets() throws {
        var cursor = try section("FIELDSETS")
        let count = try cursor.count(atMost: USDCReader.maxEntries * 4)
        fieldSets = try integers(&cursor, count: count)
    }

    private mutating func readPaths() throws {
        var cursor = try section("PATHS")
        let total = try cursor.count(atMost: USDCReader.maxEntries)
        let count = try cursor.count(atMost: total)
        let indices = try integers(&cursor, count: count)
        let elements = try integers(&cursor, count: count)
        let jumps = try integers(&cursor, count: count)
        paths = [PathEntry](repeating: PathEntry(), count: total)
        guard count > 0 else { return }
        var pending: [(start: Int, parent: Int)] = [(0, -1)]
        var textBytes = 0
        while let (start, root) = pending.popLast() {
            var current = start
            var parent = root
            while true {
                guard current >= 0, current < count else { throw ModelReaderError.malformed }
                let position = current
                current += 1
                let target = indices[position]
                guard target >= 0, target < Int64(total), !paths[Int(target)].isSet else { throw ModelReaderError.malformed }
                var entry = PathEntry(isSet: true)
                if parent < 0 {
                    entry.text = "/"
                } else {
                    let element = elements[position]
                    entry.parent = parent
                    entry.isProperty = element < 0
                    entry.element = try token(element.magnitude)
                    entry.text = text(of: entry, under: paths[parent])
                    textBytes += entry.text.utf8.count
                    guard entry.text.utf8.count <= USDLayer.maxPathBytes, textBytes <= USDCReader.maxTokenBytes else {
                        throw ModelReaderError.tooComplex
                    }
                }
                paths[Int(target)] = entry
                let jump = jumps[position]
                let hasChild = jump > 0 || jump == -1
                let hasSibling = jump >= 0
                if hasChild {
                    if hasSibling {
                        guard jump < Int64(count - position), pending.count < count else { throw ModelReaderError.malformed }
                        pending.append((position + Int(jump), parent))
                    }
                    parent = Int(target)
                } else if !hasSibling {
                    break
                }
            }
        }
    }

    private func text(of entry: PathEntry, under parent: PathEntry) -> String {
        if entry.isProperty {
            return parent.text + "." + entry.element
        }
        if entry.element.hasPrefix("{") {
            return parent.text
        }
        return parent.text == "/" ? "/" + entry.element : parent.text + "/" + entry.element
    }

    private mutating func prim(for path: Int, depth: Int = 0) throws -> Int? {
        if let index = primIndices[path] {
            return index
        }
        guard depth < USDLayer.maxDepth * 2 else { throw ModelReaderError.tooComplex }
        let entry = paths[path]
        guard entry.parent >= 0 else {
            primIndices[path] = 0
            return 0
        }
        guard !entry.isProperty, let parent = try prim(for: entry.parent, depth: depth + 1) else { return nil }
        let index: Int
        if entry.element.hasPrefix("{") {
            let selection = entry.element.dropFirst().dropLast().split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard selection.count == 2, !selection[1].isEmpty else {
                primIndices[path] = parent
                return parent
            }
            let set = String(selection[0]), variant = String(selection[1])
            var owner = parent
            if paths[entry.parent].element.hasPrefix("{"), paths[entry.parent].element.hasSuffix("=}"), let above = primIndices[paths[entry.parent].parent] {
                owner = above
            }
            if let existing = layer.prims[owner].variants[set]?[variant] {
                index = existing
            } else {
                index = try layer.add(name: layer.prims[owner].name, path: layer.prims[owner].path, limit: USDLayer.maxPrims)
                layer.prims[owner].variants[set, default: [:]][variant] = index
            }
        } else {
            index = try layer.child(of: parent, named: entry.element, limit: USDLayer.maxPrims)
        }
        primIndices[path] = index
        return index
    }

    private mutating func readSpecs() throws {
        var cursor = try section("SPECS")
        let count = try cursor.count(atMost: USDCReader.maxEntries)
        let pathIndices = try integers(&cursor, count: count)
        let setIndices = try integers(&cursor, count: count)
        let types = try integers(&cursor, count: count)
        var order: [(prim: Int, names: [String])] = []
        for index in 0 ..< count {
            let pathIndex = pathIndices[index]
            guard pathIndex >= 0, pathIndex < Int64(paths.count), paths[Int(pathIndex)].isSet else { throw ModelReaderError.malformed }
            let path = Int(pathIndex)
            guard let type = SpecType(rawValue: types[index]) else { continue }
            var values: [String: Representation] = [:]
            let start = setIndices[index]
            var position = start
            while true {
                guard position >= 0, position < Int64(fieldSets.count), position - start <= Int64(USDCReader.maxFieldsPerSpec) else {
                    throw ModelReaderError.malformed
                }
                let field = fieldSets[Int(position)]
                if field < 0 || field == Int64(UInt32.max) {
                    break
                }
                guard field < Int64(fields.count) else { throw ModelReaderError.malformed }
                values[fields[Int(field)].name] = fields[Int(field)].value
                position += 1
            }
            switch type {
            case .pseudoRoot:
                primIndices[path] = 0
                for (name, value) in values where name != "primChildren" {
                    layer.metadata[name] = try decode(value)
                }
                order.append((0, try values["primChildren"].map { try decode($0).names } ?? []))
            case .prim, .variant:
                guard let target = try prim(for: path) else { continue }
                let names = try apply(values, to: target)
                order.append((target, names))
            case .attribute, .relationship:
                let entry = paths[path]
                guard entry.isProperty, entry.parent >= 0, let owner = try prim(for: entry.parent) else { continue }
                layer.prims[owner].properties[entry.element] = try property(values, relationship: type == .relationship)
            }
        }
        for (prim, names) in order where !names.isEmpty {
            try budget.take(names.count)
            var rank: [String: Int] = [:]
            for (index, name) in names.enumerated() {
                rank[name] = index
            }
            let children = layer.prims[prim].children.map { (index: $0, rank: rank[layer.prims[$0].name] ?? .max) }
            layer.prims[prim].children = children.sorted { $0.rank < $1.rank }.map(\.index)
        }
    }

    private mutating func apply(_ values: [String: Representation], to index: Int) throws -> [String] {
        var names: [String] = []
        for (name, representation) in values {
            switch name {
            case "specifier":
                layer.prims[index].specifier = representation.payload == 0 ? .define : representation.payload == 1 ? .over : .abstract
            case "typeName":
                layer.prims[index].typeName = try decode(representation).text ?? ""
            case "primChildren":
                names = try decode(representation).names
            case "active", "references", "payload", "specializes":
                layer.prims[index].metadata[name] = try decode(representation)
            case "inheritPaths":
                layer.prims[index].metadata["inherits"] = try decode(representation)
            case "variantSelection":
                layer.prims[index].metadata["variants"] = try decode(representation)
            default:
                continue
            }
        }
        return names
    }

    private mutating func property(_ values: [String: Representation], relationship: Bool) throws -> USDProperty {
        var property = USDProperty()
        property.isRelationship = relationship
        for (name, representation) in values {
            switch name {
            case "default":
                property.value = try decode(representation)
            case "timeSamples":
                property.samples = try samples(representation)
            case "typeName":
                property.typeName = try decode(representation).text ?? ""
            case "interpolation":
                property.interpolation = try decode(representation).text
            case "elementSize":
                if let size = try decode(representation).double, size >= 1, size <= 4096 {
                    property.elementSize = Int(size)
                }
            case "bindMaterialAs":
                property.overridesDescendants = try decode(representation).text == "strongerThanDescendants"
            case "connectionPaths", "targetPaths":
                property.targets = try decode(representation).names
            default:
                continue
            }
        }
        return property
    }

    private mutating func samples(_ representation: Representation) throws -> [(time: Double, value: USDValue)] {
        guard representation.kind == .timeSamples else { return [] }
        var cursor = try cursor(at: representation.payload)
        let times = try decode(try recursive(&cursor)).values ?? []
        try jump(&cursor)
        let count = try cursor.count(atMost: USDCReader.maxEntries)
        guard count == times.count, count <= cursor.remaining / 8 else { throw ModelReaderError.malformed }
        try budget.take(count)
        var result: [(time: Double, value: USDValue)] = []
        for time in times {
            let value = Representation(raw: try cursor.u64())
            guard time.isFinite else { throw ModelReaderError.malformed }
            result.append((time, try decode(value)))
        }
        return result.sorted { $0.time < $1.time }
    }

    private func jump(_ cursor: inout ByteCursor) throws {
        let start = Int64(cursor.offset)
        let offset = Int64(bitPattern: try cursor.u64())
        let (target, overflow) = start.addingReportingOverflow(offset)
        guard !overflow, target >= 0, target <= Int64(bytes.count) else { throw ModelReaderError.malformed }
        cursor.offset = Int(target)
    }

    private func recursive(_ cursor: inout ByteCursor) throws -> Representation {
        try jump(&cursor)
        return Representation(raw: try cursor.u64())
    }

    private mutating func decode(_ representation: Representation, depth: Int = 0) throws -> USDValue {
        if let value = cache[representation] {
            return value
        }
        guard depth < 16 else { throw ModelReaderError.tooComplex }
        guard let kind = representation.kind else { return .none }
        let value: USDValue
        if representation.isArray {
            value = try array(representation, kind: kind)
        } else if representation.isInlined {
            value = try inlined(representation, kind: kind)
        } else {
            value = try stored(representation, kind: kind, depth: depth)
        }
        try budget.take(1)
        cache[representation] = value
        return value
    }

    private static func shape(_ kind: Kind) -> (components: Int, bytes: Int)? {
        switch kind {
        case .bool, .uchar: return (1, 1)
        case .half: return (1, 2)
        case .int, .uint, .float: return (1, 4)
        case .int64, .uint64, .double, .timeCode: return (1, 8)
        case .vec2h: return (2, 2)
        case .vec3h: return (3, 2)
        case .vec4h, .quath: return (4, 2)
        case .vec2f, .vec2i: return (2, 4)
        case .vec3f, .vec3i: return (3, 4)
        case .vec4f, .vec4i, .quatf: return (4, 4)
        case .vec2d: return (2, 8)
        case .vec3d: return (3, 8)
        case .vec4d, .quatd: return (4, 8)
        case .matrix2d: return (4, 8)
        case .matrix3d: return (9, 8)
        case .matrix4d: return (16, 8)
        default: return nil
        }
    }

    private func number(_ cursor: inout ByteCursor, kind: Kind, width: Int) throws -> Double {
        let raw = try cursor.unsigned(width)
        switch kind {
        case .bool, .uchar, .uint, .uint64: return Double(raw)
        case .int: return Double(Int32(truncatingIfNeeded: raw))
        case .int64: return Double(Int64(bitPattern: raw))
        case .vec2i, .vec3i, .vec4i: return Double(Int32(truncatingIfNeeded: raw))
        default:
            switch width {
            case 2: return Double(USDCReader.half(UInt16(truncatingIfNeeded: raw)))
            case 4: return Double(Float(bitPattern: UInt32(truncatingIfNeeded: raw)))
            default: return Double(bitPattern: raw)
            }
        }
    }

    private func numbers(_ cursor: inout ByteCursor, kind: Kind, width: Int, count: Int) throws -> [Double] {
        var result: [Double] = []
        result.reserveCapacity(count)
        switch kind {
        case .float, .vec2f, .vec3f, .vec4f, .quatf:
            for _ in 0 ..< count { result.append(Double(try cursor.float())) }
        case .int, .vec2i, .vec3i, .vec4i:
            for _ in 0 ..< count { result.append(Double(Int32(bitPattern: try cursor.u32()))) }
        case .double, .vec2d, .vec3d, .vec4d, .quatd, .timeCode, .matrix2d, .matrix3d, .matrix4d:
            for _ in 0 ..< count {
                let low = UInt64(try cursor.u32()), high = UInt64(try cursor.u32())
                result.append(Double(bitPattern: high << 32 | low))
            }
        default:
            for _ in 0 ..< count { result.append(try number(&cursor, kind: kind, width: width)) }
        }
        return result
    }

    static func half(_ bits: UInt16) -> Float {
        let sign: Float = bits & 0x8000 != 0 ? -1 : 1
        let exponent = Int((bits >> 10) & 0x1f)
        let mantissa = Float(bits & 0x3ff)
        if exponent == 0 {
            return sign * mantissa / 1024 * Float(sign: .plus, exponent: -14, significand: 1)
        }
        if exponent == 31 {
            return mantissa == 0 ? sign * .infinity : .nan
        }
        return sign * (1 + mantissa / 1024) * Float(sign: .plus, exponent: exponent - 15, significand: 1)
    }

    private static func isQuaternion(_ kind: Kind) -> Bool {
        kind == .quatd || kind == .quatf || kind == .quath
    }

    private static func realFirst(_ values: inout [Double]) {
        for start in stride(from: 0, to: values.count - 3, by: 4) {
            let real = values[start + 3]
            values[start + 3] = values[start + 2]
            values[start + 2] = values[start + 1]
            values[start + 1] = values[start]
            values[start] = real
        }
    }

    private mutating func array(_ representation: Representation, kind: Kind) throws -> USDValue {
        let isText = kind == .token || kind == .string || kind == .asset
        let shape = USDCReader.shape(kind)
        guard isText || shape != nil else { return .none }
        guard representation.payload != 0 else {
            return isText ? .strings([]) : .numbers([], width: shape?.components ?? 1)
        }
        var cursor = try cursor(at: representation.payload)
        if minor < 5 {
            _ = try cursor.u32()
        }
        let count = minor < 7 ? Int(try cursor.u32()) : try cursor.count(atMost: budget.values)
        if isText {
            guard count <= cursor.remaining / 4 else { throw ModelReaderError.malformed }
            try budget.take(count)
            var result: [String] = []
            result.reserveCapacity(count)
            for _ in 0 ..< count {
                let index = UInt64(try cursor.u32())
                result.append(kind == .string ? try string(index) : try token(index))
            }
            return .strings(result)
        }
        guard let (components, width) = shape else { return .none }
        let (total, overflow) = count.multipliedReportingOverflow(by: components)
        guard !overflow else { throw ModelReaderError.tooComplex }
        try budget.take(total)
        var result: [Double] = []
        if representation.isCompressed, count >= USDCReader.minimumCompressedCount {
            guard components == 1 else { throw ModelReaderError.malformed }
            result = try compressed(&cursor, kind: kind, width: width, count: count)
        } else {
            guard total <= cursor.remaining / width else { throw ModelReaderError.malformed }
            result = try numbers(&cursor, kind: kind, width: width, count: total)
        }
        if USDCReader.isQuaternion(kind) {
            USDCReader.realFirst(&result)
        }
        return .numbers(result, width: components)
    }

    private func compressed(_ cursor: inout ByteCursor, kind: Kind, width: Int, count: Int) throws -> [Double] {
        switch kind {
        case .int, .int64:
            return try integers(&cursor, count: count, wide: kind == .int64).map(Double.init)
        case .uint:
            return try integers(&cursor, count: count).map { Double(UInt32(truncatingIfNeeded: $0)) }
        case .uint64:
            return try integers(&cursor, count: count, wide: true).map { Double(UInt64(bitPattern: $0)) }
        case .half, .float, .double:
            switch try cursor.u8() {
            case UInt8(ascii: "i"):
                return try integers(&cursor, count: count).map(Double.init)
            case UInt8(ascii: "t"):
                let size = Int(try cursor.u32())
                guard size <= cursor.remaining / width, size <= count else { throw ModelReaderError.malformed }
                var table: [Double] = []
                table.reserveCapacity(size)
                for _ in 0 ..< size {
                    table.append(try number(&cursor, kind: kind, width: width))
                }
                return try integers(&cursor, count: count).map {
                    guard $0 >= 0, $0 < Int64(table.count) else { throw ModelReaderError.malformed }
                    return table[Int($0)]
                }
            default:
                throw ModelReaderError.malformed
            }
        default:
            throw ModelReaderError.malformed
        }
    }

    private func inlined(_ representation: Representation, kind: Kind) throws -> USDValue {
        let payload = representation.payload
        let low = UInt32(truncatingIfNeeded: payload)
        func small(_ index: Int) -> Double {
            Double(Int8(truncatingIfNeeded: payload >> (8 * index)))
        }
        switch kind {
        case .bool: return .bool(low & 0xff != 0)
        case .uchar: return .number(Double(low & 0xff))
        case .int, .int64: return .number(Double(Int32(bitPattern: low)))
        case .uint, .uint64: return .number(Double(low))
        case .half: return .number(Double(USDCReader.half(UInt16(truncatingIfNeeded: low))))
        case .float, .double, .timeCode: return .number(Double(Float(bitPattern: low)))
        case .string: return .string(try string(payload))
        case .token: return .string(try token(payload))
        case .asset: return .asset(try token(payload))
        case .vec2d, .vec2f, .vec2h, .vec2i: return .numbers((0 ..< 2).map(small), width: 2)
        case .vec3d, .vec3f, .vec3h, .vec3i: return .numbers((0 ..< 3).map(small), width: 3)
        case .vec4d, .vec4f, .vec4h, .vec4i: return .numbers((0 ..< 4).map(small), width: 4)
        case .matrix2d, .matrix3d, .matrix4d:
            let size = kind == .matrix2d ? 2 : kind == .matrix3d ? 3 : 4
            var values = [Double](repeating: 0, count: size * size)
            for index in 0 ..< size {
                values[index * size + index] = small(index)
            }
            return .numbers(values, width: size * size)
        case .specifier, .permission, .variability: return .number(Double(low))
        case .dictionary: return .dictionary([:])
        default: return .none
        }
    }

    private mutating func stored(_ representation: Representation, kind: Kind, depth: Int) throws -> USDValue {
        var cursor = try cursor(at: representation.payload)
        if let (components, width) = USDCReader.shape(kind) {
            var values: [Double] = []
            for _ in 0 ..< components {
                values.append(try number(&cursor, kind: kind, width: width))
            }
            if USDCReader.isQuaternion(kind) {
                USDCReader.realFirst(&values)
            }
            return components == 1 ? .number(values[0]) : .numbers(values, width: components)
        }
        switch kind {
        case .tokenVector, .pathVector, .stringVector:
            return .strings(try items(&cursor, kind: kind))
        case .doubleVector:
            let count = try cursor.count(atMost: USDCReader.maxEntries)
            guard count <= cursor.remaining / 8 else { throw ModelReaderError.malformed }
            try budget.take(count)
            var values: [Double] = []
            for _ in 0 ..< count {
                values.append(try cursor.double())
            }
            return .numbers(values, width: 1)
        case .tokenListOp:
            return .strings(try listOperation(&cursor) { try $0.items(&$1, kind: .tokenVector) })
        case .stringListOp:
            return .strings(try listOperation(&cursor) { try $0.items(&$1, kind: .stringVector) })
        case .pathListOp:
            return .strings(try listOperation(&cursor) { try $0.items(&$1, kind: .pathVector) })
        case .referenceListOp:
            return .references(try listOperation(&cursor) { try $0.references(&$1, isPayload: false) })
        case .payloadListOp:
            return .references(try listOperation(&cursor) { try $0.references(&$1, isPayload: true) })
        case .payload:
            return .references([try reference(&cursor, isPayload: true)])
        case .variantSelectionMap:
            let count = try cursor.count(atMost: 1024)
            try budget.take(count)
            var result: [String: USDValue] = [:]
            for _ in 0 ..< count {
                let key = try string(UInt64(try cursor.u32()))
                result[key] = .string(try string(UInt64(try cursor.u32())))
            }
            return .dictionary(result)
        case .dictionary:
            let count = try cursor.count(atMost: 4096)
            try budget.take(count)
            var result: [String: USDValue] = [:]
            for _ in 0 ..< count {
                let key = try string(UInt64(try cursor.u32()))
                result[key] = try decode(try recursive(&cursor), depth: depth + 1)
            }
            return .dictionary(result)
        default:
            return .none
        }
    }

    private mutating func items(_ cursor: inout ByteCursor, kind: Kind) throws -> [String] {
        let count = try cursor.count(atMost: USDCReader.maxEntries)
        guard count <= cursor.remaining / 4 else { throw ModelReaderError.malformed }
        try budget.take(count)
        var result: [String] = []
        result.reserveCapacity(count)
        for _ in 0 ..< count {
            let index = UInt64(try cursor.u32())
            switch kind {
            case .pathVector: result.append(try path(index))
            case .stringVector: result.append(try string(index))
            default: result.append(try token(index))
            }
        }
        return result
    }

    private mutating func listOperation<Item>(_ cursor: inout ByteCursor, items: (inout USDCReader, inout ByteCursor) throws -> [Item]) throws -> [Item] {
        let header = try cursor.u8()
        var lists: [UInt8: [Item]] = [:]
        for flag: UInt8 in [2, 4, 32, 64, 8, 16] where header & flag != 0 {
            lists[flag] = try items(&self, &cursor)
        }
        return [2, 32, 4, 64].flatMap { lists[$0] ?? [] }
    }

    private mutating func references(_ cursor: inout ByteCursor, isPayload: Bool) throws -> [USDReference] {
        let count = try cursor.count(atMost: 1024)
        try budget.take(count)
        var result: [USDReference] = []
        for _ in 0 ..< count {
            result.append(try reference(&cursor, isPayload: isPayload))
        }
        return result
    }

    private mutating func reference(_ cursor: inout ByteCursor, isPayload: Bool) throws -> USDReference {
        let asset = try string(UInt64(try cursor.u32()))
        let primPath = try path(UInt64(try cursor.u32()))
        if !isPayload || minor >= 8 {
            _ = try cursor.advance(16)
        }
        if !isPayload {
            let count = try cursor.count(atMost: 4096)
            try budget.take(count)
            for _ in 0 ..< count {
                _ = try cursor.u32()
                _ = try recursive(&cursor)
            }
        }
        return USDReference(asset: asset, primPath: primPath == "/" ? "" : primPath)
    }
}

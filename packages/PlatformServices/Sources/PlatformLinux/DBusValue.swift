import Foundation

public enum DBusError: Error, Equatable {
    case malformed
    case unavailable
    case disconnected
    case remote(name: String)
}

public indirect enum DBusValue: Equatable {
    case byte(UInt8)
    case bool(Bool)
    case int16(Int16)
    case uint16(UInt16)
    case int32(Int32)
    case uint32(UInt32)
    case int64(Int64)
    case uint64(UInt64)
    case double(Double)
    case string(String)
    case objectPath(String)
    case signature(String)
    case array(of: String, [DBusValue])
    case structure([DBusValue])
    case entry(DBusValue, DBusValue)
    case variant(DBusValue)

    public static func dictionary(_ values: [String: DBusValue]) -> DBusValue {
        .array(of: "{sv}", values.sorted { $0.key < $1.key }.map { .entry(.string($0.key), .variant($0.value)) })
    }

    public var signature: String {
        switch self {
        case .byte: return "y"
        case .bool: return "b"
        case .int16: return "n"
        case .uint16: return "q"
        case .int32: return "i"
        case .uint32: return "u"
        case .int64: return "x"
        case .uint64: return "t"
        case .double: return "d"
        case .string: return "s"
        case .objectPath: return "o"
        case .signature: return "g"
        case let .array(element, _): return "a" + element
        case let .structure(fields): return "(" + fields.map(\.signature).joined() + ")"
        case let .entry(key, value): return "{" + key.signature + value.signature + "}"
        case .variant: return "v"
        }
    }

    public var text: String? {
        switch self {
        case let .string(text), let .objectPath(text): return text
        default: return nil
        }
    }

    public var elements: [DBusValue]? {
        if case let .array(_, values) = self { return values }
        return nil
    }

    public subscript(key: String) -> DBusValue? {
        for case let .entry(.string(name), .variant(value)) in elements ?? [] where name == key { return value }
        return nil
    }

    static func alignment(_ type: UInt8) -> Int {
        switch type {
        case UInt8(ascii: "n"), UInt8(ascii: "q"): return 2
        case UInt8(ascii: "b"), UInt8(ascii: "i"), UInt8(ascii: "u"), UInt8(ascii: "s"), UInt8(ascii: "o"), UInt8(ascii: "a"): return 4
        case UInt8(ascii: "x"), UInt8(ascii: "t"), UInt8(ascii: "d"), UInt8(ascii: "("), UInt8(ascii: "{"): return 8
        default: return 1
        }
    }
}

struct DBusWriter {
    private(set) var bytes: [UInt8] = []

    mutating func align(_ size: Int) {
        while bytes.count % size != 0 { bytes.append(0) }
    }

    mutating func integer<T: FixedWidthInteger>(_ value: T) {
        align(MemoryLayout<T>.size)
        withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
    }

    mutating func append(_ other: [UInt8]) { bytes += other }

    mutating func write(_ value: DBusValue) {
        switch value {
        case let .byte(value): bytes.append(value)
        case let .bool(value): integer(UInt32(value ? 1 : 0))
        case let .int16(value): integer(value)
        case let .uint16(value): integer(value)
        case let .int32(value): integer(value)
        case let .uint32(value): integer(value)
        case let .int64(value): integer(value)
        case let .uint64(value): integer(value)
        case let .double(value): integer(value.bitPattern)
        case let .string(text), let .objectPath(text):
            integer(UInt32(text.utf8.count))
            bytes += Array(text.utf8) + [0]
        case let .signature(text):
            bytes += [UInt8(text.utf8.count)] + Array(text.utf8) + [0]
        case let .array(element, values):
            integer(UInt32(0))
            let length = bytes.count - 4
            align(element.utf8.first.map(DBusValue.alignment) ?? 1)
            let start = bytes.count
            values.forEach { write($0) }
            withUnsafeBytes(of: UInt32(bytes.count - start).littleEndian) { bytes.replaceSubrange(length..<(length + 4), with: $0) }
        case let .structure(fields):
            align(8)
            fields.forEach { write($0) }
        case let .entry(key, value):
            align(8)
            write(key)
            write(value)
        case let .variant(value):
            write(.signature(value.signature))
            write(value)
        }
    }
}

struct DBusReader {
    private let bytes: [UInt8]
    private let bigEndian: Bool
    private(set) var position: Int

    init(_ bytes: [UInt8], bigEndian: Bool, position: Int = 0) {
        self.bytes = bytes
        self.bigEndian = bigEndian
        self.position = position
    }

    mutating func align(_ size: Int) throws {
        try skip((size - position % size) % size)
    }

    mutating func integer<T: FixedWidthInteger>(_: T.Type = T.self) throws -> T {
        try align(MemoryLayout<T>.size)
        let start = position
        try skip(MemoryLayout<T>.size)
        let ordered = bigEndian ? Array(bytes[start..<position]) : bytes[start..<position].reversed()
        return ordered.reduce(0) { ($0 << 8) | T(truncatingIfNeeded: $1) }
    }

    mutating func values(_ signature: String) throws -> [DBusValue] {
        var types = Array(signature.utf8)[...]
        var values: [DBusValue] = []
        while !types.isEmpty { values.append(try value(&types, depth: 0)) }
        return values
    }

    private mutating func skip(_ count: Int) throws {
        guard count >= 0, count <= bytes.count - position else { throw DBusError.malformed }
        position += count
    }

    private mutating func text(_ length: Int) throws -> String {
        let start = position
        try skip(length)
        guard let text = String(validatingUTF8: bytes[start..<position].map(CChar.init(bitPattern:)) + [0]), text.utf8.count == length else { throw DBusError.malformed }
        try skip(1)
        return text
    }

    private mutating func value(_ types: inout ArraySlice<UInt8>, depth: Int) throws -> DBusValue {
        guard depth < 64, let type = types.popFirst() else { throw DBusError.malformed }
        switch type {
        case UInt8(ascii: "y"): return .byte(try integer())
        case UInt8(ascii: "b"):
            let value: UInt32 = try integer()
            guard value < 2 else { throw DBusError.malformed }
            return .bool(value == 1)
        case UInt8(ascii: "n"): return .int16(try integer())
        case UInt8(ascii: "q"): return .uint16(try integer())
        case UInt8(ascii: "i"): return .int32(try integer())
        case UInt8(ascii: "u"): return .uint32(try integer())
        case UInt8(ascii: "x"): return .int64(try integer())
        case UInt8(ascii: "t"): return .uint64(try integer())
        case UInt8(ascii: "d"): return .double(Double(bitPattern: try integer()))
        case UInt8(ascii: "s"): return .string(try text(Int(try integer(UInt32.self))))
        case UInt8(ascii: "o"): return .objectPath(try text(Int(try integer(UInt32.self))))
        case UInt8(ascii: "g"): return .signature(try text(Int(try integer(UInt8.self))))
        case UInt8(ascii: "v"):
            var inner = Array(try text(Int(try integer(UInt8.self))).utf8)[...]
            let value = try self.value(&inner, depth: depth + 1)
            guard inner.isEmpty else { throw DBusError.malformed }
            return .variant(value)
        case UInt8(ascii: "a"):
            let element = try Self.element(types)
            types = types.dropFirst(element.count)
            let length = Int(try integer(UInt32.self))
            try align(DBusValue.alignment(element[element.startIndex]))
            guard length <= bytes.count - position else { throw DBusError.malformed }
            let end = position + length
            var values: [DBusValue] = []
            while position < end {
                var type = element
                values.append(try value(&type, depth: depth + 1))
            }
            guard position == end else { throw DBusError.malformed }
            return .array(of: String(decoding: element, as: UTF8.self), values)
        case UInt8(ascii: "("):
            try align(8)
            var fields: [DBusValue] = []
            while types.first != UInt8(ascii: ")") { fields.append(try value(&types, depth: depth + 1)) }
            types.removeFirst()
            guard !fields.isEmpty else { throw DBusError.malformed }
            return .structure(fields)
        case UInt8(ascii: "{"):
            try align(8)
            let key = try value(&types, depth: depth + 1)
            let value = try self.value(&types, depth: depth + 1)
            guard types.popFirst() == UInt8(ascii: "}") else { throw DBusError.malformed }
            return .entry(key, value)
        default: throw DBusError.malformed
        }
    }

    /// The single complete type at the start of a signature.
    private static func element(_ types: ArraySlice<UInt8>) throws -> ArraySlice<UInt8> {
        var open = 0
        for index in types.indices {
            switch types[index] {
            case UInt8(ascii: "("), UInt8(ascii: "{"): open += 1
            case UInt8(ascii: ")"), UInt8(ascii: "}"): open -= 1
            case UInt8(ascii: "a"): continue
            default: break
            }
            if open == 0 { return types[types.startIndex...index] }
            if open < 0 { break }
        }
        throw DBusError.malformed
    }
}

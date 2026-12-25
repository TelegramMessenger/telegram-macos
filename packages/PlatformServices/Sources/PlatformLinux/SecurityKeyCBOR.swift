enum CBORValue: Hashable {
    case unsigned(UInt64)
    case negative(UInt64)
    case bytes([UInt8])
    case text(String)
    case list([CBORValue])
    case map([CBORValue: CBORValue])
    case flag(Bool)
    case null

    static let maximumDepth = 4

    init?(encoded: [UInt8]) {
        var reader = CBORReader(encoded)
        guard let value = reader.value(depth: 0), reader.isAtEnd else { return nil }
        self = value
    }

    subscript(key: CBORValue) -> CBORValue? {
        guard case let .map(entries) = self else { return nil }
        return entries[key]
    }

    var number: UInt64? {
        guard case let .unsigned(value) = self else { return nil }
        return value
    }

    var data: [UInt8]? {
        guard case let .bytes(value) = self else { return nil }
        return value
    }

    var string: String? {
        guard case let .text(value) = self else { return nil }
        return value
    }

    var isTrue: Bool { self == .flag(true) }

    var values: [CBORValue] {
        guard case let .list(values) = self else { return [] }
        return values
    }

    var encoded: [UInt8] {
        switch self {
        case let .unsigned(value): return Self.head(0, value)
        case let .negative(value): return Self.head(1, value)
        case let .bytes(bytes): return Self.head(2, UInt64(bytes.count)) + bytes
        case let .text(text): return Self.head(3, UInt64(text.utf8.count)) + text.utf8
        case let .list(values): return Self.head(4, UInt64(values.count)) + values.flatMap(\.encoded)
        case let .map(entries):
            let sorted = entries.map { ($0.key.encoded, $0.value.encoded) }.sorted { $0.0.lexicographicallyPrecedes($1.0) }
            return Self.head(5, UInt64(entries.count)) + sorted.flatMap { $0.0 + $0.1 }
        case let .flag(value): return [value ? 0xf5 : 0xf4]
        case .null: return [0xf6]
        }
    }

    private static func head(_ major: UInt8, _ value: UInt64) -> [UInt8] {
        guard value > 23 else { return [major << 5 | UInt8(value)] }
        let size = value <= 0xff ? 0 : value <= 0xffff ? 1 : value <= 0xffff_ffff ? 2 : 3
        return [major << 5 | UInt8(24 + size)] + (0 ..< 1 << size).reversed().map { UInt8(truncatingIfNeeded: value >> UInt64($0 * 8)) }
    }
}

extension CBORValue: ExpressibleByIntegerLiteral, ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByDictionaryLiteral {
    init(integerLiteral value: Int64) {
        self = value < 0 ? .negative(UInt64(-1 - value)) : .unsigned(UInt64(value))
    }

    init(stringLiteral value: String) {
        self = .text(value)
    }

    init(booleanLiteral value: Bool) {
        self = .flag(value)
    }

    init(dictionaryLiteral elements: (CBORValue, CBORValue)...) {
        self = .map(Dictionary(elements) { $1 })
    }
}

private struct CBORReader {
    private let bytes: [UInt8]
    private var position = 0

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    var isAtEnd: Bool { position == bytes.count }

    mutating func value(depth: Int) -> CBORValue? {
        guard let (major, argument) = head() else { return nil }
        switch (major, argument) {
        case (0, _): return .unsigned(argument)
        case (1, _): return .negative(argument)
        case (2, _): return take(argument).map { .bytes(Array($0)) }
        case (3, _): return take(argument).map { .text(String(decoding: $0, as: UTF8.self)) }
        case (4, _): return list(argument, depth: depth + 1)
        case (5, _): return map(argument, depth: depth + 1)
        case (7, 20), (7, 21): return .flag(argument == 21)
        case (7, 22): return .null
        default: return nil
        }
    }

    private mutating func list(_ count: UInt64, depth: Int) -> CBORValue? {
        guard depth <= CBORValue.maximumDepth else { return nil }
        var values: [CBORValue] = []
        for _ in 0 ..< count {
            guard let value = value(depth: depth) else { return nil }
            values.append(value)
        }
        return .list(values)
    }

    private mutating func map(_ count: UInt64, depth: Int) -> CBORValue? {
        guard depth <= CBORValue.maximumDepth else { return nil }
        var entries: [CBORValue: CBORValue] = [:], previous: [UInt8] = []
        for _ in 0 ..< count {
            let start = position
            guard start < bytes.count, [0, 1, 3].contains(bytes[start] >> 5), let key = value(depth: depth) else { return nil }
            let encoded = Array(bytes[start ..< position])
            guard previous.lexicographicallyPrecedes(encoded), let value = value(depth: depth), entries.updateValue(value, forKey: key) == nil else { return nil }
            previous = encoded
        }
        return .map(entries)
    }

    private mutating func head() -> (major: UInt8, argument: UInt64)? {
        guard let first = take(1)?.first else { return nil }
        let major = first >> 5, short = first & 31
        guard short > 23 else { return (major, UInt64(short)) }
        guard short < 28, major != 7, let argument = take(1 << UInt64(short - 24))?.reduce(0, { $0 << 8 | UInt64($1) }),
              argument >= [24, 0x100, 0x1_0000, 0x1_0000_0000][Int(short - 24)] else { return nil }
        return (major, argument)
    }

    private mutating func take(_ count: UInt64) -> ArraySlice<UInt8>? {
        guard count <= UInt64(bytes.count - position) else { return nil }
        let start = position
        position += Int(count)
        return bytes[start ..< position]
    }
}

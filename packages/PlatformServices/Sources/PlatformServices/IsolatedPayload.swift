import Foundation

public struct IsolatedWriter {
    public private(set) var data = Data()

    public init(capacity: Int = 0) { data.reserveCapacity(capacity) }

    public static func write(capacity: Int = 0, _ body: (inout IsolatedWriter) -> Void) -> Data {
        var writer = IsolatedWriter(capacity: capacity)
        body(&writer)
        return writer.data
    }

    @inlinable public mutating func put<T: FixedWidthInteger>(_ value: T) { put(word: UInt64(truncatingIfNeeded: value), bytes: T.bitWidth / 8) }

    @usableFromInline mutating func put(word: UInt64, bytes: Int) {
        if bytes == 1 { return data.append(UInt8(truncatingIfNeeded: word)) }
        let word = word.bigEndian >> (64 - bytes * 8)
        data.append(contentsOf: (0 ..< bytes).lazy.map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) })
    }

    public mutating func put(_ value: Bool) { data.append(value ? 1 : 0) }
    public mutating func put(_ value: Float) { put(value.bitPattern) }
    public mutating func put(_ value: Double) { put(value.bitPattern) }

    public mutating func put(_ value: Data) {
        put(UInt32(value.count))
        append(value)
    }

    mutating func append(_ value: Data) { data.append(value) }

    public mutating func put(_ value: [UInt8]) {
        put(UInt32(value.count))
        data.append(contentsOf: value)
    }

    public mutating func put(_ value: String) {
        put(UInt32(value.utf8.count))
        data.append(contentsOf: value.utf8)
    }

    public mutating func put<T>(_ value: T?, _ write: (inout IsolatedWriter, T) -> Void) {
        put(value != nil)
        if let value { write(&self, value) }
    }

    public mutating func put<T>(_ values: [T], _ write: (inout IsolatedWriter, T) -> Void) {
        put(UInt32(values.count))
        for value in values { write(&self, value) }
    }
}

public struct IsolatedReader {
    private let data: Data
    private var position: Int

    public init(_ data: Data) {
        self.data = data
        position = data.startIndex
    }

    public static func read<T>(_ data: Data, _ body: (inout IsolatedReader) throws -> T) -> T? {
        var reader = IsolatedReader(data)
        guard let value = try? body(&reader), reader.position == data.endIndex else { return nil }
        return value
    }

    public func check(_ condition: Bool) throws {
        guard condition else { throw IsolatedFailureCode.malformedInput }
    }

    @inlinable public mutating func integer<T: FixedWidthInteger>(_: T.Type = T.self, in range: ClosedRange<T> = T.min ... T.max) throws -> T {
        let value = T(truncatingIfNeeded: try word(bytes: T.bitWidth / 8))
        try check(range.contains(value))
        return value
    }

    @usableFromInline mutating func word(bytes: Int) throws -> UInt64 {
        try check(bytes <= data.endIndex - position)
        var value: UInt64 = 0
        for index in position ..< position + bytes { value = value << 8 | UInt64(data[index]) }
        position += bytes
        return value
    }

    public mutating func raw<T: RawRepresentable>(_: T.Type = T.self) throws -> T where T.RawValue: FixedWidthInteger {
        guard let value = T(rawValue: try integer()) else { throw IsolatedFailureCode.malformedInput }
        return value
    }

    public mutating func bool() throws -> Bool { try integer(UInt8.self, in: 0 ... 1) == 1 }

    public mutating func float() throws -> Float {
        let value = Float(bitPattern: try integer())
        try check(value.isFinite)
        return value
    }

    public mutating func double() throws -> Double {
        let value = Double(bitPattern: try integer())
        try check(value.isFinite)
        return value
    }

    public mutating func bytes(maximum: Int) throws -> Data {
        let part = try slice(maximum: maximum)
        return part.subdata(in: part.startIndex ..< part.endIndex)
    }

    public mutating func slice(maximum: Int) throws -> Data {
        let count = Int(try integer(UInt32.self))
        try check(count <= maximum && count <= data.endIndex - position)
        defer { position += count }
        return data[position ..< position + count]
    }

    public mutating func string(maximum: Int) throws -> String {
        let bytes = try slice(maximum: maximum)
        guard let value = String(data: bytes, encoding: .utf8) else { throw IsolatedFailureCode.malformedInput }
        return value.utf8.count == bytes.count ? value : "\u{feff}" + value
    }

    public mutating func optional<T>(_ read: (inout IsolatedReader) throws -> T) throws -> T? {
        try bool() ? try read(&self) : nil
    }

    public mutating func array<T>(maximum: Int, minimumBytes: Int = 1, _ read: (inout IsolatedReader) throws -> T) throws -> [T] {
        let count = Int(try integer(UInt32.self))
        try check(count <= maximum && count <= (data.endIndex - position) / max(minimumBytes, 1))
        return try (0 ..< count).map { _ in try read(&self) }
    }
}

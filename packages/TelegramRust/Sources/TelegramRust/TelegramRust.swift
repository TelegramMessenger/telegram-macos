@_exported import CTelegramRust

public extension TelegramRustAnswer {
    var object: UInt64? { state == TELEGRAM_RUST_DONE ? id : nil }

    var bytes: [UInt8]? {
        guard let object else { return nil }
        defer { _ = loom_bridge_free(object) }
        var bytes = [UInt8](repeating: 0, count: length)
        return loom_bridge_read(object, &bytes, length) ? bytes : nil
    }
}

public extension [UInt8] {
    @inlinable mutating func append<Word: FixedWidthInteger>(littleEndian word: Word) {
        for shift in stride(from: 0, to: Word.bitWidth, by: 8) { append(UInt8(truncatingIfNeeded: word >> shift)) }
    }

    @inlinable mutating func append(counted bytes: some Collection<UInt8>) {
        append(littleEndian: UInt32(bytes.count))
        append(contentsOf: bytes)
    }

    mutating func append(strings: [String]) {
        append(littleEndian: UInt32(strings.count))
        for string in strings { append(counted: string.utf8) }
    }
}

public struct TelegramRustReader {
    public let bytes: [UInt8]
    public var offset = 0

    public init(_ bytes: [UInt8]) { self.bytes = bytes }

    @inlinable public mutating func word<Word: FixedWidthInteger>(_: Word.Type = Word.self) -> Word? {
        guard bytes.count - offset >= MemoryLayout<Word>.size else { return nil }
        var value: Word = 0
        for index in 0 ..< MemoryLayout<Word>.size { value |= Word(truncatingIfNeeded: bytes[offset &+ index]) &<< Word(truncatingIfNeeded: index &* 8) }
        offset &+= MemoryLayout<Word>.size
        return value
    }

    @inlinable public mutating func u8() -> UInt8? { word() }
    @inlinable public mutating func u32() -> UInt32? { word() }
    @inlinable public mutating func u64() -> UInt64? { word() }
    @inlinable public mutating func f64() -> Double? { u64().map(Double.init(bitPattern:)) }
    @inlinable public mutating func count() -> Int? { u32().map(Int.init) }

    @inlinable public mutating func items(of size: Int) -> Int? {
        count().flatMap { $0 <= (bytes.count - offset) / size ? $0 : nil }
    }

    @inlinable public mutating func slice() -> ArraySlice<UInt8>? {
        guard let length = count(), bytes.count - offset >= length else { return nil }
        defer { offset += length }
        return bytes[offset ..< offset + length]
    }

    @inlinable public mutating func string() -> String? { slice().map { String(decoding: $0, as: UTF8.self) } }
    public mutating func strings() -> [String] { (0 ..< (items(of: 4) ?? 0)).compactMap { _ in string() } }
}

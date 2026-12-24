struct ByteCursor {
    let bytes: [UInt8]
    var offset = 0

    init(_ bytes: [UInt8], offset: Int = 0) {
        self.bytes = bytes
        self.offset = offset
    }

    var remaining: Int { bytes.count - offset }
    var isAtEnd: Bool { offset >= bytes.count }

    mutating func advance(_ count: Int) throws -> Range<Int> {
        guard count >= 0, count <= remaining else { throw ModelReaderError.malformed }
        defer { offset += count }
        return offset ..< offset + count
    }

    mutating func unsigned(_ width: Int, bigEndian: Bool = false) throws -> UInt64 {
        let range = try advance(width)
        var value: UInt64 = 0
        if bigEndian {
            for index in range {
                value = value << 8 | UInt64(bytes[index])
            }
        } else {
            for index in range.reversed() {
                value = value << 8 | UInt64(bytes[index])
            }
        }
        return value
    }

    mutating func u8() throws -> UInt8 { UInt8(truncatingIfNeeded: try unsigned(1)) }
    mutating func u16() throws -> UInt16 { UInt16(truncatingIfNeeded: try unsigned(2)) }
    mutating func u32() throws -> UInt32 { UInt32(truncatingIfNeeded: try unsigned(4)) }
    mutating func u64() throws -> UInt64 { try unsigned(8) }
    mutating func float() throws -> Float { Float(bitPattern: try u32()) }
    mutating func double() throws -> Double { Double(bitPattern: try u64()) }

    mutating func count(atMost limit: Int) throws -> Int {
        let value = try u64()
        guard value <= UInt64(max(0, limit)) else { throw ModelReaderError.tooComplex }
        return Int(value)
    }

    mutating func line() -> Range<Int>? {
        guard !isAtEnd else { return nil }
        let start = offset
        while offset < bytes.count, bytes[offset] != 10, bytes[offset] != 13 {
            offset += 1
        }
        let end = offset
        if offset < bytes.count, bytes[offset] == 13 {
            offset += 1
        }
        if offset < bytes.count, bytes[offset] == 10 {
            offset += 1
        }
        return start ..< end
    }

    mutating func word(in limit: Int) -> Range<Int>? {
        while offset < limit, ByteCursor.isSpace(bytes[offset]) {
            offset += 1
        }
        guard offset < limit else { return nil }
        let start = offset
        while offset < limit, !ByteCursor.isSpace(bytes[offset]) {
            offset += 1
        }
        return start ..< offset
    }

    mutating func word() -> Range<Int>? {
        word(in: bytes.count)
    }

    func text(_ range: Range<Int>) -> String {
        String(decoding: bytes[range], as: UTF8.self)
    }

    func matches(_ range: Range<Int>, _ keyword: StaticString) -> Bool {
        guard range.count == keyword.utf8CodeUnitCount else { return false }
        return text(range) == keyword.description
    }

    static func isSpace(_ byte: UInt8) -> Bool {
        byte == 32 || (byte >= 9 && byte <= 13)
    }
}

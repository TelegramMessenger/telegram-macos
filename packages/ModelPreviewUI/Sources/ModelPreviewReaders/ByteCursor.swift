struct ByteCursor {
    let bytes: [UInt8]
    let end: Int
    var offset = 0

    init(_ bytes: [UInt8], offset: Int = 0) {
        self.init(bytes, in: offset ..< max(offset, bytes.count))
    }

    init(_ bytes: [UInt8], in range: Range<Int>) {
        self.bytes = bytes
        end = min(range.upperBound, bytes.count)
        offset = range.lowerBound
    }

    var remaining: Int { end - offset }
    var isAtEnd: Bool { offset >= end }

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

    mutating func u8() throws -> UInt8 {
        guard offset < end else { throw ModelReaderError.malformed }
        offset += 1
        return bytes[offset - 1]
    }

    mutating func u16() throws -> UInt16 { UInt16(truncatingIfNeeded: try unsigned(2)) }

    @inline(__always)
    mutating func u32() throws -> UInt32 {
        guard remaining >= 4 else { throw ModelReaderError.malformed }
        let start = offset
        offset = start &+ 4
        return UInt32(bytes[start]) | UInt32(bytes[start &+ 1]) << 8 | UInt32(bytes[start &+ 2]) << 16 | UInt32(bytes[start &+ 3]) << 24
    }

    mutating func u64() throws -> UInt64 { try unsigned(8) }
    mutating func float() throws -> Float { Float(bitPattern: try u32()) }
    mutating func double() throws -> Double { Double(bitPattern: try u64()) }

    mutating func count(atMost limit: Int) throws -> Int {
        let value = try u64()
        guard value <= UInt64(max(0, limit)) else { throw ModelReaderError.tooComplex }
        return Int(value)
    }

    mutating func line() -> Range<Int>? {
        var comment: Int?
        return line(comment: &comment)
    }

    @inline(__always)
    mutating func line(comment: inout Int?) -> Range<Int>? {
        guard !isAtEnd else { return nil }
        let start = offset
        var index = start
        while index < end {
            let byte = bytes[index]
            if byte <= 35 {
                if byte == 10 || byte == 13 { break }
                if byte == 35, comment == nil { comment = index }
            }
            index += 1
        }
        offset = index
        if offset < end, bytes[offset] == 13 {
            offset += 1
        }
        if offset < end, bytes[offset] == 10 {
            offset += 1
        }
        return start ..< index
    }

    mutating func word(in limit: Int) -> Range<Int>? {
        var index = offset
        while index < limit, ByteCursor.isSpace(bytes[index]) { index += 1 }
        let start = index
        while index < limit, !ByteCursor.isSpace(bytes[index]) { index += 1 }
        offset = index
        return start < index ? start ..< index : nil
    }

    mutating func word() -> Range<Int>? {
        word(in: end)
    }

    func text(_ range: Range<Int>) -> String {
        String(decoding: bytes[range], as: UTF8.self)
    }

    static func key(_ word: String) -> UInt64 { ByteCursor(Array(word.utf8)).key(0 ..< word.utf8.count) }

    func key(_ word: Range<Int>) -> UInt64 {
        guard word.count <= 8 else { return 0 }
        var key: UInt64 = 0
        for index in word {
            guard bytes[index] > 0 else { return 0 }
            key = key << 8 | UInt64(bytes[index])
        }
        return key
    }

    func integer(_ range: Range<Int>) -> Int? {
        let isNegative = !range.isEmpty && bytes[range.lowerBound] == UInt8(ascii: "-")
        let digits = isNegative ? range.dropFirst() : range
        guard (1 ... 18).contains(digits.count) else { return Int(text(range)) }
        var value = 0
        for index in digits {
            let digit = bytes[index] &- 48
            guard digit < 10 else { return Int(text(range)) }
            value = value &* 10 &+ Int(digit)
        }
        return isNegative ? -value : value
    }

    mutating func float(in limit: Int) -> Float? {
        let start = offset
        if let value = decimal(in: limit), value.bitPattern & 0x1fff_ffff != 0x1000_0000, value == 0 || abs(value) >= 1e-30 { return Float(value) }
        offset = start
        return word(in: limit).flatMap { Float(text($0)) }
    }

    mutating func double(in limit: Int) -> Double? {
        let start = offset
        if let value = decimal(in: limit) { return value }
        offset = start
        return word(in: limit).flatMap { Double(text($0)) }
    }

    private mutating func decimal(in limit: Int) -> Double? {
        while offset < limit, ByteCursor.isSpace(bytes[offset]) { offset += 1 }
        return ByteCursor.decimal(bytes, &offset, limit: limit)
    }

    @inline(__always)
    static func decimal(_ bytes: [UInt8], _ offset: inout Int, limit: Int) -> Double? {
        var index = offset, mantissa: UInt64 = 0, exponent = 0
        let isNegative = index < limit && bytes[index] == UInt8(ascii: "-")
        if isNegative { index += 1 }
        let whole = index
        while index < limit, bytes[index] &- 48 < 10 {
            mantissa = mantissa &* 10 &+ UInt64(bytes[index] &- 48)
            index += 1
        }
        var count = index - whole
        guard count > 0 else { return nil }
        if index < limit, bytes[index] == UInt8(ascii: ".") {
            index += 1
            let part = index
            while index < limit, bytes[index] &- 48 < 10 {
                mantissa = mantissa &* 10 &+ UInt64(bytes[index] &- 48)
                index += 1
            }
            exponent = part - index
            count += index - part
            guard exponent < 0 else { return nil }
        }
        guard count <= 18, mantissa <= 1 << 53 else { return nil }
        if limit - index >= 4, bytes[index] | 32 == UInt8(ascii: "e") {
            let sign = bytes[index + 1], tens = bytes[index + 2] &- 48, ones = bytes[index + 3] &- 48
            guard sign == UInt8(ascii: "-") || sign == UInt8(ascii: "+"), tens < 10, ones < 10 else { return nil }
            let power = Int(tens) * 10 + Int(ones)
            exponent += sign == UInt8(ascii: "-") ? -power : power
            index += 4
        }
        guard index >= limit || ByteCursor.isSpace(bytes[index]), abs(exponent) <= 22 else { return nil }
        offset = index
        let size = exponent < 0 ? Double(mantissa) / ByteCursor.powers[-exponent] : Double(mantissa) * ByteCursor.powers[exponent]
        return isNegative ? -size : size
    }

    private static let powers: [Double] = [1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22]

    @inline(__always)
    static func isSpace(_ byte: UInt8) -> Bool {
        byte <= 32 && (byte == 32 || (byte >= 9 && byte <= 13))
    }
}

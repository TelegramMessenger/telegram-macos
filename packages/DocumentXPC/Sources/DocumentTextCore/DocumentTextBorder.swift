import Foundation

struct DocumentTextBytes {
    let bytes: [UInt8]
    var offset = 0

    mutating func u8() -> UInt8? {
        guard offset < bytes.count else { return nil }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func u16() -> UInt16? {
        guard bytes.count - offset >= 2 else { return nil }
        defer { offset += 2 }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    mutating func u32() -> Int? {
        guard bytes.count - offset >= 4 else { return nil }
        defer { offset += 4 }
        let value = UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
        return Int(exactly: value)
    }

    mutating func u64() -> UInt64? {
        guard bytes.count - offset >= 8 else { return nil }
        defer { offset += 8 }
        var value: UInt64 = 0
        for index in 0 ..< 8 { value |= UInt64(bytes[offset + index]) << (index * 8) }
        return value
    }

    mutating func slice() -> ArraySlice<UInt8>? {
        guard let length = u32(), bytes.count - offset >= length else { return nil }
        defer { offset += length }
        return bytes[offset ..< offset + length]
    }

    mutating func span(in source: ArraySlice<UInt8>) -> String? {
        guard let present = u8(), let start = u32(), let end = u32() else { return nil }
        guard present == 1, start <= end, end <= source.count else { return nil }
        let base = source.startIndex
        return String(decoding: source[base + start ..< base + end], as: UTF8.self)
    }

    static func appendU32(_ value: Int, to out: inout [UInt8]) {
        let word = UInt32(value)
        out.append(UInt8(word & 0xff))
        out.append(UInt8((word >> 8) & 0xff))
        out.append(UInt8((word >> 16) & 0xff))
        out.append(UInt8((word >> 24) & 0xff))
    }

    static func appendSlice(_ bytes: ArraySlice<UInt8>, to out: inout [UInt8]) {
        appendU32(bytes.count, to: &out)
        out.append(contentsOf: bytes)
    }
}

extension UInt8 {
    @inline(__always) var isASCIILetter: Bool { (self | 0x20) &- 0x61 < 26 }

    @inline(__always) var asciiHexDigit: UInt8? {
        if self &- 0x30 < 10 { return self - 0x30 }
        let lower = self | 0x20
        return lower &- 0x61 < 6 ? lower - 0x57 : nil
    }
}

func draftEditsPut(_ value: UInt64, _ out: inout [UInt8]) {
    for shift in stride(from: 0, to: 64, by: 8) { out.append(UInt8(truncatingIfNeeded: value >> shift)) }
}

func draftEditsPut(_ value: String, _ out: inout [UInt8]) {
    draftEditsPut(UInt64(value.utf8.count), &out)
    out.append(contentsOf: value.utf8)
}

func draftEditsPut(_ range: Range<Int>, _ out: inout [UInt8]) {
    draftEditsPut(UInt64(bitPattern: Int64(range.lowerBound)), &out)
    draftEditsPut(UInt64(bitPattern: Int64(range.upperBound)), &out)
}

struct DraftReader {
    var bytes: ArraySlice<UInt8>
    let wordSize: Int

    mutating func number(signed: Bool = false) -> Int? {
        guard bytes.count >= wordSize else { return nil }
        var value: UInt64 = 0
        for i in 0 ..< wordSize { value |= UInt64(bytes[bytes.startIndex + i]) << (8 * i) }
        bytes.removeFirst(wordSize)
        return signed ? Int(Int64(bitPattern: value)) : Int(exactly: value)
    }

    mutating func text() -> String? {
        guard let length = number(), length <= bytes.count else { return nil }
        defer { bytes.removeFirst(length) }
        return String(decoding: bytes.prefix(length), as: UTF8.self)
    }
}

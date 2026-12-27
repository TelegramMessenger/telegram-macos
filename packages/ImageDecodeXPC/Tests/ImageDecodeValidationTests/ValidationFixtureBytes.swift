func validationBigEndianBytes(_ value: Int, _ count: Int = 4) -> [UInt8] {
    (0 ..< count).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
}

func validationJPEGSegment(_ marker: UInt8, _ body: [UInt8], length: Int? = nil) -> [UInt8] {
    [0xff, marker] + validationBigEndianBytes(length ?? body.count + 2, 2) + body
}

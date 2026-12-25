struct VP8BitWriter {
    private(set) var bytes = [UInt8]()
    private var range = 254
    private var value = 0
    private var delayed = 0
    private var bitCount = -8

    @discardableResult
    @inline(__always) mutating func put(_ bit: Bool, _ probability: UInt8) -> Bool {
        put(bit, split: (range * Int(probability)) >> 8)
    }

    @discardableResult
    @inline(__always) mutating func put(_ bit: Bool) -> Bool {
        put(bit, split: range >> 1)
    }

    mutating func put(_ number: Int, bits: Int) {
        for bit in stride(from: bits - 1, through: 0, by: -1) { put(number >> bit & 1 == 1) }
    }

    mutating func putSigned(_ number: Int, bits: Int) {
        guard put(number != 0) else { return }
        put(abs(number) << 1 | (number < 0 ? 1 : 0), bits: bits + 1)
    }

    @inline(__always) private mutating func put(_ bit: Bool, split: Int) -> Bool {
        if bit {
            value += split + 1
            range -= split + 1
        } else {
            range = split
        }
        if range < 127 {
            let shift = (range + 1).leadingZeroBitCount - (Int.bitWidth - 8)
            range = (range + 1) << shift - 1
            value <<= shift
            bitCount += shift
            if bitCount > 0 { flush() }
        }
        return bit
    }

    private mutating func flush() {
        let shift = 8 + bitCount, bits = value >> shift
        value -= bits << shift
        bitCount -= 8
        guard bits & 0xFF != 0xFF else {
            delayed += 1
            return
        }
        let carries = bits & 0x100 != 0
        if carries, !bytes.isEmpty { bytes[bytes.count - 1] &+= 1 }
        for _ in 0 ..< delayed { bytes.append(carries ? 0 : 0xFF) }
        delayed = 0
        bytes.append(UInt8(truncatingIfNeeded: bits))
    }

    mutating func finish() -> [UInt8] {
        put(0, bits: 9 - bitCount)
        bitCount = 0
        flush()
        return bytes
    }
}

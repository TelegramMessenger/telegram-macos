public struct PlatformCRC32 {
    private static let table: [UInt32] = {
        var table: [UInt32] = (0 ..< 256).map { index in
            (0 ..< 8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
        }
        for index in 256 ..< 2048 { table.append(table[Int(table[index - 256] & 255)] ^ (table[index - 256] >> 8)) }
        return table
    }()

    private var remainder = UInt32.max
    public var value: UInt32 { ~remainder }

    public init() {}

    public mutating func update(_ bytes: [UInt8]) {
        let table = Self.table
        precondition(table.count == 2048)
        var index = 0, remainder = remainder
        while index < bytes.count &- 7 {
            let low = remainder ^ (UInt32(bytes[index]) | UInt32(bytes[index &+ 1]) << 8 | UInt32(bytes[index &+ 2]) << 16 | UInt32(bytes[index &+ 3]) << 24)
            let first = table[1792 &+ Int(low & 255)] ^ table[1536 &+ Int(low >> 8 & 255)] ^ table[1280 &+ Int(low >> 16 & 255)] ^ table[1024 &+ Int(low >> 24)]
            let second = table[768 &+ Int(bytes[index &+ 4])] ^ table[512 &+ Int(bytes[index &+ 5])] ^ table[256 &+ Int(bytes[index &+ 6])] ^ table[Int(bytes[index &+ 7])]
            remainder = first ^ second
            index &+= 8
        }
        while index < bytes.count {
            remainder = table[Int(UInt8(truncatingIfNeeded: remainder) ^ bytes[index])] ^ (remainder >> 8)
            index += 1
        }
        self.remainder = remainder
    }
}

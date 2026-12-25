public enum HEIFBitstream {
    private static let maximumUnits = 1024
    private static let maximumOtherBytes = 1 << 16

    public static func holdsOnePicture(isAV1: Bool, configuration: [UInt8], data: [UInt8]) -> Bool {
        isAV1 ? frames(data) == 1 : pictures(data, configuration: configuration) == 1
    }

    private static func pictures(_ data: [UInt8], configuration: [UInt8]) -> Int? {
        guard configuration.count >= 23, configuration[0] == 1 else { return nil }
        var at = 23, sets = 0, listed = Int(configuration[22])
        for _ in 0 ..< Int(configuration[22]) {
            guard at + 3 <= configuration.count else { return nil }
            let count = Int(configuration[at + 1]) << 8 | Int(configuration[at + 2])
            at += 3
            listed += count
            guard listed <= maximumUnits else { return nil }
            for _ in 0 ..< count {
                guard at + 2 <= configuration.count else { return nil }
                let length = Int(configuration[at]) << 8 | Int(configuration[at + 1])
                at += 2
                guard length >= 2, length <= configuration.count - at, !holdsStartCode(configuration[at ..< at + length]) else { return nil }
                if configuration[at] >> 1 & 63 == 33 { sets += 1 }
                at += length
            }
        }
        guard sets <= 1 else { return nil }
        let width = Int(configuration[21] & 3) + 1
        var found = 0, units = 0, other = 0
        at = 0
        while at < data.count {
            guard width <= data.count - at else { return nil }
            let length = data[at ..< at + width].reduce(0) { $0 << 8 | Int($1) }
            at += width
            guard length >= 2, length <= data.count - at, !holdsStartCode(data[at ..< at + length]) else { return nil }
            let kind = data[at] >> 1 & 63
            units += 1
            if kind >= 32 { other += length }
            guard kind != 33, units <= maximumUnits, other <= maximumOtherBytes else { return nil }
            if kind < 32, length > 2, data[at + 2] & 0x80 != 0 { found += 1 }
            at += length
        }
        return found
    }

    private static func holdsStartCode(_ unit: ArraySlice<UInt8>) -> Bool {
        var zeros = 0
        for byte in unit {
            if zeros >= 2, byte < 3 { return true }
            zeros = byte == 0 ? zeros + 1 : 0
        }
        return false
    }

    private static func frames(_ data: [UInt8]) -> Int? {
        var at = 0, found = 0, units = 0
        while at < data.count {
            let header = data[at]
            at += header & 4 == 0 ? 1 : 2
            var length = 0
            if header & 2 == 0 {
                length = data.count - at
            } else {
                var shift = 0, byte: UInt8 = 0x80
                while byte & 0x80 != 0 {
                    guard shift < 35, at < data.count else { return nil }
                    byte = data[at]
                    length |= Int(byte & 0x7f) << shift
                    shift += 7
                    at += 1
                }
            }
            guard length >= 0, length <= data.count - at else { return nil }
            let kind = header >> 3 & 15
            units += 1
            guard (1 ... 6).contains(kind) || kind == 15, units <= maximumUnits else { return nil }
            if kind == 3 || kind == 6 { found += 1 }
            at += length
        }
        return found
    }
}

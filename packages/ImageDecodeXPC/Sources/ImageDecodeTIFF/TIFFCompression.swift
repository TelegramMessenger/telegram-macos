import BoundedInflate

enum TIFFCompression: Int {
    case none = 1
    case ccittRLE = 2
    case group3 = 3
    case group4 = 4
    case lzw = 5
    case jpeg = 7
    case deflate = 8
    case ccittRLEW = 32771
    case oldDeflate = 32946
    case packBits = 32773

    static let spareBytes = 65536

    var allowsPredictor: Bool { [.lzw, .deflate, .oldDeflate].contains(self) }
    var isDeflate: Bool { self == .deflate || self == .oldDeflate }
    var isFax: Bool { [.ccittRLE, .group3, .group4, .ccittRLEW].contains(self) }

    func expanded(_ source: [UInt8], in range: Range<Int>, size: Int, isCancelled: () -> Bool) -> [UInt8] {
        switch self {
        case .none, .ccittRLE, .group3, .group4, .ccittRLEW, .jpeg: return []
        case .lzw: return Self.lzw(source, in: range, size: size, isCancelled: isCancelled)
        case .deflate, .oldDeflate:
            guard range.count > 2 else { return [] }
            return BoundedInflate.decompress(source, in: range.dropFirst(2), format: .raw, maximumOutputSize: size + Self.spareBytes, allowsTrailingBytes: true, keepsPartialOutput: true) ?? []
        case .packBits: return Self.packBits(source, in: range, size: size, isCancelled: isCancelled)
        }
    }

    private static func packBits(_ source: [UInt8], in range: Range<Int>, size: Int, isCancelled: () -> Bool) -> [UInt8] {
        var output: [UInt8] = [], position = range.lowerBound
        output.reserveCapacity(size)
        var steps = 0
        while position < range.upperBound, output.count < size {
            steps += 1
            if steps & 0xffff == 0, isCancelled() { break }
            let header = Int(source[position]), room = size - output.count
            position += 1
            if header < 128 {
                guard header < range.upperBound - position else { break }
                output.append(contentsOf: source[position ..< position + min(header + 1, room)])
                position += header + 1
            } else if header > 128 {
                guard position < range.upperBound else { break }
                output.append(contentsOf: repeatElement(source[position], count: min(257 - header, room)))
                position += 1
            }
        }
        return output
    }

    private static func lzw(_ source: [UInt8], in range: Range<Int>, size: Int, isCancelled: () -> Bool) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: size), written = 0
        var strings = [UInt64](repeating: 0, count: 4096)
        var next = 258, width = 9, limit = 1 << 9, last: UInt64 = 0
        let isOld = range.count > 1 && source[range.lowerBound] == 0 && source[range.lowerBound + 1] & 1 == 1, early = isOld ? 0 : 1
        var bits: UInt64 = 0, available = 0, position = range.lowerBound, steps = 0
        while written < size {
            steps += 1
            if steps & 0xffff == 0, isCancelled() { break }
            if available < width {
                while available <= 48, position < range.upperBound {
                    bits = isOld ? bits | UInt64(source[position]) << UInt64(available) : bits << 8 | UInt64(source[position])
                    available += 8
                    position += 1
                }
                guard available >= width else { break }
            }
            available -= width
            let code = Int(truncatingIfNeeded: isOld ? bits : bits >> UInt64(available)) & (limit - 1)
            if isOld { bits >>= UInt64(width) }
            if code == 256 {
                (next, width, limit, last) = (258, 9, 1 << 9, 0)
                continue
            }
            guard code != 257, code < next || code == next && last != 0 else { break }
            if last != 0, next < 4096 {
                strings[next] = last + 1
                next += 1
                if next == limit - early, width < 12 { (width, limit) = (width + 1, limit << 1) }
            }
            let start = written
            if code < 256 {
                output[written] = UInt8(truncatingIfNeeded: code)
                written += 1
                last = UInt64(start) << 32 | 1
            } else {
                let from = Int(strings[code] >> 32), length = Int(strings[code] & 0xffff_ffff)
                written = min(size, start + length)
                for index in start ..< written { output[index] = output[index - start + from] }
                last = UInt64(start) << 32 | UInt64(length)
            }
        }
        output.removeLast(size - written)
        return output
    }
}

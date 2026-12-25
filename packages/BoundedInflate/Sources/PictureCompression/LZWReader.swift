public enum LZWReader {
    public static func expand(_ source: [UInt8], in range: Range<Int>, size: Int, isReversed: Bool = false, growsEarly: Bool = true, isCancelled: () -> Bool) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: min(size, max(1 << 16, range.count * 4))), written = 0
        var strings = [UInt64](repeating: 0, count: 4096)
        var next = 258, width = 9, limit = 1 << 9, last: UInt64 = 0
        let early = growsEarly ? 1 : 0
        var bits: UInt64 = 0, available = 0, position = range.lowerBound, steps = 0
        while written < size {
            steps += 1
            if steps & 0xffff == 0, isCancelled() { break }
            if available < width {
                while available <= 48, position < range.upperBound {
                    bits = isReversed ? bits | UInt64(source[position]) << UInt64(available) : bits << 8 | UInt64(source[position])
                    available += 8
                    position += 1
                }
                guard available >= width else { break }
            }
            available -= width
            let code = Int(truncatingIfNeeded: isReversed ? bits : bits >> UInt64(available)) & (limit - 1)
            if isReversed { bits >>= UInt64(width) }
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
            if output.count - written < 4096, output.count < size { output += [UInt8](repeating: 0, count: min(size - output.count, output.count)) }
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
        output.removeLast(output.count - written)
        return output
    }
}

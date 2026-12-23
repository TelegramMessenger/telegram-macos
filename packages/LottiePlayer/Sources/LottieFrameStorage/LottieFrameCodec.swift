import Foundation

package enum LottieFrameCodec {
    private static let hashBits = 13
    private static let minimumMatch = 4
    private static let trailingLiterals = 5
    private static let matchFreeTail = 12
    private static let maximumOffset = 65535
    private static let linkBits = 14
    private static let linkMask = (1 << linkBits) - 1
    private static let searchDepth = 4
    private static let goodMatch = 64

    package static func encode(_ frame: [UInt8], frameSize: Int, into destination: inout [UInt8]) -> Data? {
        guard frameSize > 1, frameSize <= Int(Int32.max), frame.count >= frameSize, destination.count >= frameSize - 1 else { return nil }
        guard let length = compress(frame, count: frameSize, into: &destination, limit: frameSize - 1) else {
            return Data(frame[0 ..< frameSize])
        }
        return Data(destination[0 ..< length])
    }

    package static func decode(_ stored: [UInt8], count storedCount: Int, frameSize: Int, into destination: inout [UInt8]) -> Bool {
        guard frameSize > 1, storedCount > 0, storedCount <= frameSize, stored.count >= storedCount, destination.count >= frameSize else { return false }
        if storedCount == frameSize {
            destination.replaceSubrange(0 ..< frameSize, with: stored[0 ..< frameSize])
            return true
        }
        return expand(stored, count: storedCount, into: &destination, size: frameSize)
    }

    @inline(__always)
    private static func word(_ bytes: [UInt8], _ index: Int) -> UInt32 {
        UInt32(bytes[index]) | UInt32(bytes[index + 1]) << 8 | UInt32(bytes[index + 2]) << 16 | UInt32(bytes[index + 3]) << 24
    }

    private static func compress(_ source: [UInt8], count: Int, into output: inout [UInt8], limit: Int) -> Int? {
        var written = 0
        var anchor = 0
        if count > matchFreeTail {
            var heads = [Int32](repeating: -1, count: 1 << hashBits)
            var links = [Int32](repeating: -1, count: 1 << linkBits)
            let lastStart = count - matchFreeTail
            let matchEnd = count - trailingLiterals
            var position = 0
            while position <= lastStart {
                let value = word(source, position)
                let slot = Int((value &* 2654435761) >> UInt32(32 - hashBits))
                var candidate = Int(heads[slot])
                links[position >> 2 & linkMask] = heads[slot]
                heads[slot] = Int32(truncatingIfNeeded: position)
                var length = 0
                var origin = 0
                var attempts = searchDepth
                while attempts > 0, candidate >= 0, position - candidate <= maximumOffset {
                    if position + length < matchEnd, source[candidate + length] == source[position + length], word(source, candidate) == value {
                        var end = position + minimumMatch
                        var from = candidate + minimumMatch
                        while end < matchEnd, source[end] == source[from] {
                            end += 1
                            from += 1
                        }
                        if end - position > length {
                            length = end - position
                            origin = candidate
                        }
                        if length >= goodMatch { break }
                    }
                    let next = Int(links[candidate >> 2 & linkMask])
                    guard next < candidate else { break }
                    candidate = next
                    attempts -= 1
                }
                guard length > 0 else {
                    position += 4
                    continue
                }
                var start = position
                let end = position + length
                while start > anchor, origin > 0, source[start - 1] == source[origin - 1] {
                    start -= 1
                    origin -= 1
                }
                guard let next = emit(source, literals: anchor ..< start, offset: start - origin, match: end - start, into: &output, at: written, limit: limit) else { return nil }
                written = next
                anchor = end
                position = (end + 3) & ~3
            }
        }
        return emit(source, literals: anchor ..< count, offset: 0, match: 0, into: &output, at: written, limit: limit)
    }

    private static func emit(_ source: [UInt8], literals: Range<Int>, offset: Int, match: Int, into output: inout [UInt8], at start: Int, limit: Int) -> Int? {
        let matchCode = match == 0 ? 0 : match - minimumMatch
        let required = 1 + literals.count + (literals.count >= 15 ? (literals.count - 15) / 255 + 1 : 0)
            + (match == 0 ? 0 : 2 + (matchCode >= 15 ? (matchCode - 15) / 255 + 1 : 0))
        guard required <= limit - start else { return nil }
        var index = start
        output[index] = UInt8(min(literals.count, 15) << 4 | min(matchCode, 15))
        index += 1
        if literals.count >= 15 { index = emitLength(literals.count - 15, into: &output, at: index) }
        for position in literals {
            output[index] = source[position]
            index += 1
        }
        guard match > 0 else { return index }
        output[index] = UInt8(truncatingIfNeeded: offset)
        output[index + 1] = UInt8(truncatingIfNeeded: offset >> 8)
        index += 2
        if matchCode >= 15 { index = emitLength(matchCode - 15, into: &output, at: index) }
        return index
    }

    private static func emitLength(_ length: Int, into output: inout [UInt8], at start: Int) -> Int {
        var index = start
        var remaining = length
        while remaining >= 255 {
            output[index] = 255
            index += 1
            remaining -= 255
        }
        output[index] = UInt8(remaining)
        return index + 1
    }

    private static func expand(_ input: [UInt8], count: Int, into output: inout [UInt8], size: Int) -> Bool {
        var read = 0
        var written = 0
        while read < count {
            let token = input[read]
            read += 1
            guard let literals = extended(Int(token >> 4), input, at: &read, count: count, limit: size - written), literals <= count - read else { return false }
            for _ in 0 ..< literals {
                output[written] = input[read]
                written += 1
                read += 1
            }
            if read == count { return token & 15 == 0 && written == size }
            guard count - read >= 2 else { return false }
            let offset = Int(input[read]) | Int(input[read + 1]) << 8
            read += 2
            guard offset > 0, offset <= written, let code = extended(Int(token & 15), input, at: &read, count: count, limit: size - written),
                  code + minimumMatch <= size - written else { return false }
            var from = written - offset
            for _ in 0 ..< code + minimumMatch {
                output[written] = output[from]
                written += 1
                from += 1
            }
        }
        return false
    }

    @inline(__always)
    private static func extended(_ length: Int, _ input: [UInt8], at read: inout Int, count: Int, limit: Int) -> Int? {
        guard length == 15 else { return length <= limit ? length : nil }
        var total = length
        while read < count {
            let byte = input[read]
            read += 1
            total += Int(byte)
            guard total <= limit else { return nil }
            if byte != 255 { return total }
        }
        return nil
    }
}

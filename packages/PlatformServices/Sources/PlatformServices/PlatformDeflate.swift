struct PlatformDeflate {
    private static let window = 32_768, segment = 65_535
    private static let literalLimit = 15, codeLimit = 7
    private static let codeOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    private var input = [UInt8]()
    private var start = 0
    private var dropped = 0
    private var heads = [Int32](repeating: -1, count: 1 << 15)
    private var tokens = [UInt32]()
    private var bits: UInt64 = 0
    private var bitCount = 0
    private var output: [UInt8] = [0x78, 0x01]
    private var adlerLow: UInt32 = 1, adlerHigh: UInt32 = 0

    private let stores: Bool

    init(stores: Bool = false) {
        self.stores = stores
        input.reserveCapacity(Self.window + Self.segment * 2)
        tokens.reserveCapacity(Self.segment)
    }

    mutating func write(_ bytes: [UInt8]) {
        var offset = 0
        while offset < bytes.count {
            if input.count - start == Self.segment { compress(isLast: false) }
            let length = min(bytes.count - offset, Self.segment - (input.count - start))
            input.append(contentsOf: bytes[offset ..< offset + length])
            offset += length
        }
    }

    mutating func finish() {
        compress(isLast: true)
    }

    mutating func takeOutput() -> [UInt8] {
        defer { output.removeAll(keepingCapacity: true) }
        return output
    }

    private mutating func compress(isLast: Bool) {
        updateChecksum()
        if stores { return store(isLast: isLast) }
        var literals = [Int](repeating: 0, count: 286), distances = [Int](repeating: 0, count: 30)
        findMatches(&literals, &distances)
        literals[256] = 1
        for index in 0 ..< 2 where distances[index] == 0 { distances[index] = 1 }
        let literalLengths = Self.codeLengths(literals, limit: Self.literalLimit)
        let distanceLengths = Self.codeLengths(distances, limit: Self.literalLimit)
        let header = Self.header(literalLengths, distanceLengths)
        var size = header.reduce(0) { $0 + $1.count }
        for (index, count) in literals.enumerated() {
            size += count * (Int(literalLengths[index]) + (index > 264 && index < 285 ? (index - 261) / 4 : 0))
        }
        for (index, count) in distances.enumerated() {
            size += count * (Int(distanceLengths[index]) + max(0, index / 2 - 1))
        }
        guard size < (input.count - start + 5) * 8 else { return store(isLast: isLast) }
        put(isLast ? 1 : 0, 1)
        put(2, 2)
        for field in header { put(field.value, field.count) }
        writeTokens(literalLengths, distanceLengths, size: size)
        finishBlock(isLast: isLast)
    }

    private mutating func store(isLast: Bool) {
        put(isLast ? 1 : 0, 1)
        put(0, 2)
        align()
        let length = input.count - start
        for value in [length, length ^ 0xFFFF] { output += [UInt8(value & 255), UInt8(value >> 8)] }
        output.append(contentsOf: input[start...])
        finishBlock(isLast: isLast)
    }

    private mutating func finishBlock(isLast: Bool) {
        if isLast {
            align()
            for value in [adlerHigh, adlerLow] { output += [UInt8(value >> 8), UInt8(value & 255)] }
        }
        start = input.count
        if start > Self.window {
            dropped += start - Self.window
            input.removeFirst(start - Self.window)
            start = Self.window
        }
    }

    private mutating func updateChecksum() {
        let input = input
        var index = start, adlerLow = adlerLow, adlerHigh = adlerHigh
        while index < input.count {
            let end = min(index + 5552, input.count)
            while index < end {
                adlerLow &+= UInt32(input[index])
                adlerHigh &+= adlerLow
                index += 1
            }
            adlerLow %= 65521
            adlerHigh %= 65521
        }
        self.adlerLow = adlerLow
        self.adlerHigh = adlerHigh
    }

    private mutating func findMatches(_ literals: inout [Int], _ distances: inout [Int]) {
        var tokens = [UInt32](), heads = [Int32]()
        swap(&tokens, &self.tokens)
        swap(&heads, &self.heads)
        tokens.removeAll(keepingCapacity: true)
        let input = input, dropped = dropped, end = input.count
        var index = start, misses = 0
        while index + 4 <= end {
            let next = Self.word(input, index), slot = Self.slot(next)
            let candidate = Int(heads[slot]) - dropped
            heads[slot] = Int32(index + dropped)
            if candidate >= 0, index - candidate <= Self.window, Self.word(input, candidate) == next {
                let limit = min(258, end - index)
                var length = 4
                while length < limit, input[candidate + length] == input[index + length] { length += 1 }
                literals[Self.lengthCode(length).code] += 1
                distances[Self.distanceCode(index - candidate).code] += 1
                tokens.append(1 << 31 | UInt32(length) << 16 | UInt32(index - candidate - 1))
                index += length
                if index + 3 <= end, length > 4 { heads[Self.slot(Self.word(input, index - 1))] = Int32(index - 1 + dropped) }
                misses = 0
            } else {
                misses += 1
                for byte in input[index ..< min(end, index + 1 + misses >> 6)] {
                    literals[Int(byte)] += 1
                    tokens.append(UInt32(byte))
                    index += 1
                }
            }
        }
        for byte in input[index...] {
            literals[Int(byte)] += 1
            tokens.append(UInt32(byte))
        }
        swap(&tokens, &self.tokens)
        swap(&heads, &self.heads)
    }

    private static func word(_ input: [UInt8], _ index: Int) -> UInt32 {
        UInt32(input[index]) | UInt32(input[index + 1]) << 8 | UInt32(input[index + 2]) << 16 | UInt32(input[index + 3]) << 24
    }

    private static func slot(_ word: UInt32) -> Int { Int((word &* 0x9E37_79B1) >> 17) }

    @inline(__always)
    private static func lengthCode(_ length: Int) -> (code: Int, extra: Int, value: Int) {
        let offset = length - 3
        if length == 258 { return (285, 0, 0) }
        if offset < 8 { return (257 + offset, 0, 0) }
        let extra = Int.bitWidth - 3 - offset.leadingZeroBitCount
        return (257 + 4 * extra + offset >> extra, extra, offset & (1 << extra - 1))
    }

    @inline(__always)
    private static func distanceCode(_ distance: Int) -> (code: Int, extra: Int, value: Int) {
        let offset = distance - 1
        if offset < 4 { return (offset, 0, 0) }
        let extra = Int.bitWidth - 2 - offset.leadingZeroBitCount
        return (2 * extra + offset >> extra, extra, offset & (1 << extra - 1))
    }

    private mutating func writeTokens(_ literalLengths: [UInt8], _ distanceLengths: [UInt8], size: Int) {
        let literals = zip(Self.codes(literalLengths), literalLengths).map { $0 << 8 | UInt64($1) }
        let distances = zip(Self.codes(distanceLengths), distanceLengths).map { $0 << 8 | UInt64($1) }
        var output = [UInt8](), bits = bits, bitCount = UInt64(bitCount), position = self.output.count
        swap(&output, &self.output)
        output.append(contentsOf: repeatElement(0, count: size / 8 + 16))
        for token in tokens {
            if token >> 31 == 0 {
                let code = literals[Int(token)]
                bits |= (code >> 8) << bitCount
                bitCount += code & 255
            } else {
                let length = Self.lengthCode(Int(token >> 16 & 0x7FFF)), distance = Self.distanceCode(Int(token & 0xFFFF) + 1)
                var code = literals[length.code]
                bits |= (code >> 8 | UInt64(length.value) << (code & 255)) << bitCount
                bitCount += code & 255 + UInt64(length.extra)
                Self.flush(&bits, &bitCount, &output, &position)
                code = distances[distance.code]
                bits |= (code >> 8 | UInt64(distance.value) << (code & 255)) << bitCount
                bitCount += code & 255 + UInt64(distance.extra)
            }
            Self.flush(&bits, &bitCount, &output, &position)
        }
        bits |= (literals[256] >> 8) << bitCount
        bitCount += literals[256] & 255
        Self.flush(&bits, &bitCount, &output, &position)
        output.removeLast(output.count - position)
        swap(&output, &self.output)
        self.bits = bits
        self.bitCount = Int(bitCount)
    }

    @inline(__always)
    private static func flush(_ bits: inout UInt64, _ bitCount: inout UInt64, _ output: inout [UInt8], _ position: inout Int) {
        guard bitCount >= 32 else { return }
        output[position] = UInt8(truncatingIfNeeded: bits)
        output[position + 1] = UInt8(truncatingIfNeeded: bits >> 8)
        output[position + 2] = UInt8(truncatingIfNeeded: bits >> 16)
        output[position + 3] = UInt8(truncatingIfNeeded: bits >> 24)
        position += 4
        bits >>= 32
        bitCount -= 32
    }

    private mutating func put(_ value: UInt64, _ count: Int) {
        bits |= value << UInt64(bitCount)
        bitCount += count
        guard bitCount >= 32 else { return }
        for shift in stride(from: UInt64(0), to: 32, by: 8) { output.append(UInt8(truncatingIfNeeded: bits >> shift)) }
        bits >>= 32
        bitCount -= 32
    }

    private mutating func align() {
        while bitCount > 0 {
            output.append(UInt8(truncatingIfNeeded: bits))
            bits >>= 8
            bitCount -= 8
        }
        bitCount = 0
    }

    static func codeLengths(_ frequencies: [Int], limit: Int) -> [UInt8] {
        let order = frequencies.indices.filter { frequencies[$0] > 0 }.sorted { (frequencies[$0], $0) < (frequencies[$1], $1) }
        let count = order.count
        var lengths = [UInt8](repeating: 0, count: frequencies.count)
        var weights = order.map { frequencies[$0] }
        var parents = [Int](repeating: 0, count: 2 * count - 1)
        var leaf = 0, node = count
        for next in count ..< 2 * count - 1 {
            var weight = 0
            for _ in 0 ..< 2 {
                if leaf < count, node >= next || weights[leaf] <= weights[node] {
                    weight += weights[leaf]
                    parents[leaf] = next
                    leaf += 1
                } else {
                    weight += weights[node]
                    parents[node] = next
                    node += 1
                }
            }
            weights.append(weight)
        }
        var depths = [Int](repeating: 0, count: 2 * count - 1), counts = [Int](repeating: 0, count: limit + 1)
        for index in stride(from: 2 * count - 3, through: 0, by: -1) {
            depths[index] = depths[parents[index]] + 1
            if index < count { counts[min(depths[index], limit)] += 1 }
        }
        var total = (1 ... limit).reduce(0) { $0 + counts[$1] << (limit - $1) }
        while total > 1 << limit {
            counts[limit] -= 1
            if let shorter = (1 ..< limit).last(where: { counts[$0] > 0 }) {
                counts[shorter] -= 1
                counts[shorter + 1] += 2
            }
            total -= 1
        }
        var next = 0
        for length in stride(from: limit, to: 0, by: -1) {
            for _ in 0 ..< counts[length] {
                lengths[order[next]] = UInt8(length)
                next += 1
            }
        }
        return lengths
    }

    private static func codes(_ lengths: [UInt8]) -> [UInt64] {
        var code: UInt64 = 0
        var codes = [UInt64](repeating: 0, count: lengths.count)
        for length in 1 ... UInt8(literalLimit) {
            for index in lengths.indices where lengths[index] == length {
                codes[index] = (0 ..< UInt64(length)).reduce(0) { $0 << 1 | code >> $1 & 1 }
                code += 1
            }
            code <<= 1
        }
        return codes
    }

    private static func header(_ literals: [UInt8], _ distances: [UInt8]) -> [(value: UInt64, count: Int)] {
        let literalCount = max(257, literals.lastIndex { $0 > 0 }! + 1), distanceCount = distances.lastIndex { $0 > 0 }! + 1
        let lengths = literals.prefix(literalCount) + distances.prefix(distanceCount)
        var runs = [(symbol: Int, value: Int, extra: Int)]()
        var index = 0
        while index < lengths.count {
            let length = lengths[index]
            var run = 1
            while index + run < lengths.count, lengths[index + run] == length { run += 1 }
            index += run
            if length > 0 {
                runs.append((Int(length), 0, 0))
                run -= 1
            }
            while run >= 3 {
                let part = min(run, length > 0 ? 6 : 138)
                runs.append(length > 0 ? (16, part - 3, 2) : part < 11 ? (17, part - 3, 3) : (18, part - 11, 7))
                run -= part
            }
            for _ in 0 ..< run { runs.append((Int(length), 0, 0)) }
        }
        var frequencies = [Int](repeating: 0, count: 19)
        for run in runs { frequencies[run.symbol] += 1 }
        let codeLengths = codeLengths(frequencies, limit: codeLimit), codes = codes(codeLengths)
        let used = max(4, codeOrder.lastIndex { codeLengths[$0] > 0 }! + 1)
        var fields: [(value: UInt64, count: Int)] = [(UInt64(literalCount - 257), 5), (UInt64(distanceCount - 1), 5), (UInt64(used - 4), 4)]
        fields += codeOrder.prefix(used).map { (UInt64(codeLengths[$0]), 3) }
        for run in runs {
            fields.append((codes[run.symbol], Int(codeLengths[run.symbol])))
            fields.append((UInt64(run.value), run.extra))
        }
        return fields
    }
}

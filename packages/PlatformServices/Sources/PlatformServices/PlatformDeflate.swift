public struct PlatformDeflate {
    private static let window = 32_768, segment = 65_535
    private static let literalLimit = 15, codeLimit = 7
    private static let codeOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    private var input = [UInt8]()
    private var start = 0
    private var dropped = 0
    private var heads: [Int32]
    private var tokens: [UInt64]
    private var tokenCount = 0
    private var bits: UInt64 = 0
    private var bitCount = 0
    private var output: [UInt8]
    private var adlerLow: UInt32 = 1, adlerHigh: UInt32 = 0

    private let stores: Bool, isRaw: Bool

    public init(stores: Bool = false, isRaw: Bool = false) {
        self.stores = stores
        self.isRaw = isRaw
        output = isRaw ? [] : [0x78, 0x01]
        heads = stores ? [] : [Int32](repeating: -1, count: 1 << 15)
        tokens = stores ? [] : [UInt64](repeating: 0, count: Self.segment / 4 + 2)
        input.reserveCapacity(Self.window + Self.segment * 2)
    }

    public mutating func write(_ bytes: [UInt8]) {
        var offset = 0
        while offset < bytes.count {
            if input.count - start == Self.segment { compress(isLast: false) }
            let length = min(bytes.count - offset, Self.segment - (input.count - start))
            input.append(contentsOf: bytes[offset ..< offset + length])
            offset += length
        }
    }

    public mutating func finish() {
        compress(isLast: true)
    }

    var hasFullSegment: Bool { output.count >= Self.segment }

    public mutating func takeOutput() -> [UInt8] {
        var taken = [UInt8]()
        swap(&taken, &output)
        return taken
    }

    private mutating func compress(isLast: Bool) {
        if !isRaw { updateChecksum() }
        if stores || start == input.count { return store(isLast: isLast) }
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
            for value in isRaw ? [] : [adlerHigh, adlerLow] { output += [UInt8(value >> 8), UInt8(value & 255)] }
        }
        start = min(input.count, stores ? 0 : Self.window)
        dropped += input.count - start
        input.removeFirst(input.count - start)
    }

    private mutating func updateChecksum() {
        let input = input, weights = SIMD16<UInt16>(16, 15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1)
        var index = start, low = adlerLow, high = adlerHigh
        while index < input.count {
            let blocks = min(256, (input.count - index) / 16)
            var sums = SIMD16<UInt16>(), prefixes = SIMD16<UInt32>()
            for _ in 0 ..< blocks {
                prefixes &+= SIMD16<UInt32>(truncatingIfNeeded: sums)
                sums &+= SIMD16<UInt16>(truncatingIfNeeded: Self.block(input, index))
                index &+= 16
            }
            high &+= low &* UInt32(blocks * 16) &+ prefixes.wrappedSum() &* 16 &+ (SIMD16<UInt32>(truncatingIfNeeded: sums) &* SIMD16<UInt32>(truncatingIfNeeded: weights)).wrappedSum()
            low &+= SIMD16<UInt32>(truncatingIfNeeded: sums).wrappedSum()
            if blocks == 0 {
                for byte in input[index...] {
                    low &+= UInt32(byte)
                    high &+= low
                }
                index = input.count
            }
            low %= 65521
            high %= 65521
        }
        adlerLow = low
        adlerHigh = high
    }

    @inline(__always)
    static func block(_ input: [UInt8], _ index: Int) -> SIMD16<UInt8> {
        precondition(index >= 0 && index < input.count &- 15)
        return SIMD16(
            input[index], input[index &+ 1], input[index &+ 2], input[index &+ 3], input[index &+ 4], input[index &+ 5], input[index &+ 6], input[index &+ 7],
            input[index &+ 8], input[index &+ 9], input[index &+ 10], input[index &+ 11], input[index &+ 12], input[index &+ 13], input[index &+ 14], input[index &+ 15]
        )
    }

    private mutating func findMatches(_ literals: inout [Int], _ distances: inout [Int]) {
        var tokens = [UInt64](), heads = [Int32]()
        swap(&tokens, &self.tokens)
        swap(&heads, &self.heads)
        tokenCount = Self.findMatches(input, from: start, dropped: dropped, &heads, &tokens)
        let counts = Self.countMatches(tokens[..<(tokenCount - 1)])
        for length in 4 ... 258 { literals[Self.lengthCode(length).code] += counts[length] }
        for code in 0 ..< 30 { distances[code] = counts[259 + code] }
        var index = start
        for token in tokens[..<tokenCount] {
            let end = index + Int(token >> 32)
            if index < end { for byte in input[index ..< end] { literals[Int(byte)] += 1 } }
            index = end + Int(token >> 20 & 0xFFF)
        }
        swap(&tokens, &self.tokens)
        swap(&heads, &self.heads)
    }

    @inline(never)
    private static func countMatches(_ tokens: ArraySlice<UInt64>) -> [Int] {
        var counts = [Int](repeating: 0, count: 291)
        for token in tokens {
            counts[Int(token >> 20 & 0xFFF)] &+= 1
            counts[259 &+ Int(token >> 15 & 31)] &+= 1
        }
        return counts
    }

    @inline(never)
    private static func findMatches(_ input: [UInt8], from start: Int, dropped: Int, _ heads: inout [Int32], _ tokens: inout [UInt64]) -> Int {
        let end = input.count
        precondition(start >= 0 && dropped >= 0 && dropped < Int(Int32.max) - end && heads.count == 1 << 15)
        var index = start, first = start, misses = 0, count = 0
        while index < end &- 3 {
            let next = word(input, index), current = slot(next)
            let candidate = Int(heads[current]) &- dropped, distance = index &- candidate
            var last = index, lastSlot = current, isMatch = false
            var token = UInt64(0)
            heads[current] = Int32(truncatingIfNeeded: index &+ dropped)
            if candidate >= 0, distance <= window, word(input, candidate) == next {
                let length = matchLength(input, candidate, index, limit: min(258, end &- index))
                token = UInt64(truncatingIfNeeded: index &- first) << 32 | UInt64(truncatingIfNeeded: length) << 20
                token |= UInt64(truncatingIfNeeded: distanceCode(distance).code) << 15 | UInt64(truncatingIfNeeded: distance &- 1)
                index &+= length
                if length > 4, index < end &- 2 { (last, lastSlot) = (index &- 1, slot(word(input, index &- 1))) }
                first = index
                misses = 0
                isMatch = true
            } else {
                misses &+= 1
                index = min(end, index &+ 1 &+ misses >> 6)
            }
            heads[lastSlot] = Int32(truncatingIfNeeded: last &+ dropped)
            tokens[count] = token
            count &+= isMatch ? 1 : 0
        }
        tokens[count] = UInt64(end - first) << 32
        return count + 1
    }

    @inline(__always)
    private static func matchLength(_ input: [UInt8], _ candidate: Int, _ index: Int, limit: Int) -> Int {
        var length = 4
        guard length < limit, input[candidate &+ length] == input[index &+ length] else { return length }
        while length <= limit &- 8 {
            let difference = long(input, candidate &+ length) ^ long(input, index &+ length)
            if difference != 0 { return length &+ difference.trailingZeroBitCount / 8 }
            length &+= 8
        }
        while length < limit, input[candidate &+ length] == input[index &+ length] { length &+= 1 }
        return length
    }

    @inline(__always)
    private static func word(_ input: [UInt8], _ index: Int) -> UInt32 {
        precondition(index >= 0 && index < input.count &- 3)
        return UInt32(input[index]) | UInt32(input[index &+ 1]) << 8 | UInt32(input[index &+ 2]) << 16 | UInt32(input[index &+ 3]) << 24
    }

    @inline(__always)
    private static func long(_ input: [UInt8], _ index: Int) -> UInt64 {
        precondition(index >= 0 && index < input.count &- 7)
        return UInt64(word(input, index)) | UInt64(word(input, index &+ 4)) << 32
    }

    @inline(__always)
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
        let lengths = (0 ... 258).map { length -> UInt64 in
            guard length > 3 else { return 0 }
            let (index, extra, value) = Self.lengthCode(length), code = literals[index]
            return (code >> 8 | UInt64(value) << (code & 255)) << 8 | (code & 255 + UInt64(extra))
        }
        var output = [UInt8](), position = self.output.count
        swap(&output, &self.output)
        output.append(contentsOf: [UInt8](repeating: 0, count: size / 8 + 16))
        Self.writeTokens(input, from: start, tokens, tokenCount, literals, lengths, distances, &bits, &bitCount, &output, &position)
        output.removeLast(output.count - position)
        swap(&output, &self.output)
        put(literals[256] >> 8, Int(literals[256] & 255))
    }

    private static func writeTokens(
        _ input: [UInt8], from start: Int, _ tokens: [UInt64], _ count: Int, _ literals: [UInt64], _ lengths: [UInt64], _ distances: [UInt64],
        _ pending: inout UInt64, _ pendingCount: inout Int, _ output: inout [UInt8], _ position: inout Int
    ) {
        precondition(literals.count == 286 && lengths.count == 259 && distances.count == 30 && count <= tokens.count)
        var bits = pending, bitCount = UInt64(pendingCount), next = position, index = start
        flush(&bits, &bitCount, &output, &next)
        for token in tokens[..<count] {
            let end = index &+ Int(token >> 32)
            while index < end {
                let code = literals[Int(input[index])]
                bits |= (code >> 8) << (bitCount & 63)
                bitCount &+= code & 255
                index &+= 1
                if index < end {
                    let code = literals[Int(input[index])]
                    bits |= (code >> 8) << (bitCount & 63)
                    bitCount &+= code & 255
                    index &+= 1
                }
                flush(&bits, &bitCount, &output, &next)
            }
            let size = Int(token >> 20 & 0xFFF)
            guard size > 0 else { continue }
            let length = lengths[size], slot = Int(token >> 15 & 31), distance = distances[slot]
            let extra = UInt64(max(0, slot / 2 - 1)), value = token & 0x7FFF & (1 << (extra & 63) &- 1)
            bits |= (length >> 8) << (bitCount & 63)
            bitCount &+= length & 255
            bits |= (distance >> 8 | value << (distance & 63)) << (bitCount & 63)
            bitCount &+= distance & 255 &+ extra
            flush(&bits, &bitCount, &output, &next)
            index &+= size
        }
        (pending, pendingCount, position) = (bits, Int(bitCount), next)
    }

    @inline(__always)
    private static func flush(_ bits: inout UInt64, _ bitCount: inout UInt64, _ output: inout [UInt8], _ position: inout Int) {
        precondition(position >= 0 && position < output.count &- 7)
        output[position] = UInt8(truncatingIfNeeded: bits)
        output[position &+ 1] = UInt8(truncatingIfNeeded: bits >> 8)
        output[position &+ 2] = UInt8(truncatingIfNeeded: bits >> 16)
        output[position &+ 3] = UInt8(truncatingIfNeeded: bits >> 24)
        output[position &+ 4] = UInt8(truncatingIfNeeded: bits >> 32)
        output[position &+ 5] = UInt8(truncatingIfNeeded: bits >> 40)
        output[position &+ 6] = UInt8(truncatingIfNeeded: bits >> 48)
        output[position &+ 7] = UInt8(truncatingIfNeeded: bits >> 56)
        position &+= Int(bitCount >> 3)
        bits >>= bitCount & 56
        bitCount &= 7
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

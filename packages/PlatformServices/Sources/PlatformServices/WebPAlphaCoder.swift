import Foundation

struct WebPAlphaCoder {
    private enum Token {
        case literal(UInt8)
        case copy(length: Int, distance: Int)
    }

    private struct BitWriter {
        private(set) var bytes = [UInt8]()
        private var pending: UInt64 = 0
        private var count = 0

        mutating func put(_ value: Int, _ bits: Int) {
            pending |= UInt64(value) << UInt64(count)
            count += bits
            while count >= 8 {
                bytes.append(UInt8(truncatingIfNeeded: pending))
                pending >>= 8
                count -= 8
            }
        }

        mutating func finish() -> [UInt8] {
            if count > 0 { bytes.append(UInt8(truncatingIfNeeded: pending)) }
            return bytes
        }
    }

    private struct Code {
        private(set) var lengths: [UInt8]
        private var codes: [Int]

        init(_ frequencies: [Int], limit: Int = 15) {
            codes = [Int](repeating: 0, count: frequencies.count)
            lengths = [UInt8](repeating: 0, count: frequencies.count)
            guard frequencies.lazy.filter({ $0 > 0 }).count > 1 else { return }
            lengths = PlatformDeflate.codeLengths(frequencies, limit: limit)
            var next = 0
            for length in 1 ... limit {
                for symbol in lengths.indices where Int(lengths[symbol]) == length {
                    codes[symbol] = (0 ..< length).reduce(0) { $0 << 1 | next >> $1 & 1 }
                    next += 1
                }
                next <<= 1
            }
        }

        @inline(__always) func write(_ symbol: Int, to writer: inout BitWriter) {
            writer.put(codes[symbol], Int(lengths[symbol]))
        }
    }

    private static let longest = 4096
    private static let farthest = 1 << 20 - 120
    private static let nearbyCodes: [UInt8] = {
        var codes = [UInt8](repeating: 0, count: 128)
        for (index, place) in WebPTables.nearbyDistances.enumerated() { codes[Int(place)] = UInt8(index + 1) }
        return codes
    }()

    static func encode(_ alpha: [UInt8], width: Int, height: Int) -> [UInt8] {
        let filter = palette(alpha).count > 16 ? bestFilter(alpha, width: width, height: height) : 0
        let encoded = (filter > 0 ? [0, filter] : [0]).map { filter -> [UInt8] in
            let filtered = apply(filter, to: alpha, width: width)
            let stream = stream(filtered, width: width)
            let isSmaller = stream.count < filtered.count
            return [UInt8(filter << 2 | (isSmaller ? 1 : 0))] + (isSmaller ? stream : filtered)
        }
        return encoded.min { $0.count < $1.count } ?? [0] + alpha
    }

    private static func palette(_ values: [UInt8]) -> [UInt8] {
        var used = [Bool](repeating: false, count: 256)
        for value in values { used[Int(value)] = true }
        return used.indices.filter { used[$0] }.map(UInt8.init)
    }

    private static func apply(_ filter: Int, to alpha: [UInt8], width: Int) -> [UInt8] {
        guard filter > 0 else { return alpha }
        var filtered = alpha
        var index = 1
        while index < width {
            filtered[index] = alpha[index] &- alpha[index - 1]
            index += 1
        }
        while index < alpha.count {
            let end = index + width
            filtered[index] = alpha[index] &- alpha[index - width]
            index += 1
            switch filter {
            case 1:
                while index < end {
                    filtered[index] = alpha[index] &- alpha[index - 1]
                    index += 1
                }
            case 2:
                while index < end {
                    filtered[index] = alpha[index] &- alpha[index - width]
                    index += 1
                }
            default:
                while index < end {
                    filtered[index] = alpha[index] &- UInt8(gradient(Int(alpha[index - 1]), Int(alpha[index - width]), Int(alpha[index - width - 1])))
                    index += 1
                }
            }
        }
        return filtered
    }

    @inline(__always) private static func gradient(_ left: Int, _ above: Int, _ corner: Int) -> Int { max(0, min(255, left + above - corner)) }

    private static func bestFilter(_ alpha: [UInt8], width: Int, height: Int) -> Int {
        var used = SIMD4<UInt32>.zero
        for y in stride(from: 2, to: height - 1, by: 2) {
            var mean = Int(alpha[y * width])
            for index in stride(from: y * width + 2, to: (y + 1) * width - 1, by: 2) {
                let value = Int(alpha[index]), left = Int(alpha[index - 1]), above = Int(alpha[index - width]), corner = Int(alpha[index - width - 1])
                let bins = SIMD4<UInt32>(UInt32(truncatingIfNeeded: abs(value - mean) >> 4), UInt32(truncatingIfNeeded: abs(value - left) >> 4),
                                         UInt32(truncatingIfNeeded: abs(value - above) >> 4), UInt32(truncatingIfNeeded: abs(value - gradient(left, above, corner)) >> 4))
                used |= SIMD4<UInt32>(repeating: 1) &<< bins
                mean = (3 * mean + value + 2) >> 2
            }
        }
        var best = (filter: 0, score: Int.max)
        for filter in 0 ..< 4 {
            let score = (1 ..< 16).reduce(0) { $0 + (used[filter] >> $1 & 1 == 1 ? $1 : 0) }
            if score < best.score { best = (filter, score) }
        }
        return best.filter
    }

    private static func stream(_ values: [UInt8], width: Int) -> [UInt8] {
        var writer = BitWriter()
        let palette = palette(values)
        if palette.count <= 16 {
            writer.put(1 | 3 << 1, 3)
            writer.put(palette.count - 1, 8)
            let steps = palette.indices.map { $0 == 0 ? palette[0] : palette[$0] &- palette[$0 - 1] }
            write(steps.map { Token.literal($0) }, width: palette.count, isWhole: false, to: &writer)
            let bits = palette.count > 4 ? 4 : palette.count > 2 ? 2 : 1, perByte = 8 / bits, packedWidth = (width + perByte - 1) / perByte
            var places = [UInt8](repeating: 0, count: 256), packed = [UInt8](repeating: 0, count: packedWidth * (values.count / width))
            for (index, value) in palette.enumerated() { places[Int(value)] = UInt8(index) }
            for (index, value) in values.enumerated() {
                let x = index % width
                packed[index / width * packedWidth + x / perByte] |= places[Int(value)] << UInt8(x % perByte * bits)
            }
            writer.put(0, 1)
            write(tokens(packed, width: packedWidth), width: packedWidth, isWhole: true, to: &writer)
        } else {
            writer.put(0, 1)
            write(tokens(values, width: width), width: width, isWhole: true, to: &writer)
        }
        return writer.finish()
    }

    private static func tokens(_ values: [UInt8], width: Int) -> [Token] {
        let matches = Matches(values, width: width)
        return cheapestTokens(values, width: width, matches, Prices(matches.greedyTokens(values), width: width))
    }

    private struct Matches {
        let distances: [Int]
        private(set) var lengths: [UInt16]
        private(set) var far: [Int32]

        init(_ values: [UInt8], width: Int) {
            let count = values.count
            let distances = [1, width, width + 1, max(1, width - 1)]
            var lengths = [UInt16](repeating: 0, count: count * 5), far = [Int32](repeating: 0, count: count)
            for (place, distance) in distances.enumerated() where distance < count && distances.firstIndex(of: distance) == place {
                var length = 0, index = count - 1, target = index * 5 + place
                while index >= distance {
                    length = values[index] == values[index - distance] ? min(longest, length + 1) : 0
                    lengths[target] = UInt16(truncatingIfNeeded: length)
                    index -= 1
                    target -= 5
                }
            }
            var heads = [Int32](repeating: -1, count: 1 << 14), previous = [Int32](repeating: -1, count: count)
            var index = 0, flat = 0, word = count < 4 ? 0 : UInt32(values[0]) << 8 | UInt32(values[1]) << 16 | UInt32(values[2]) << 24
            while index <= count - 4 {
                word = word >> 8 | UInt32(values[index + 3]) << 24
                let slot = Int(truncatingIfNeeded: (word &* 0x9E37_79B1) >> 18), limit = min(256, count - index), place = index * 5
                let isInsideRun = flat >= 8 && lengths[place] >= 4
                flat = index > 0 && values[index] == values[index - 1] ? flat + 1 : 1
                var candidate = isInsideRun ? -1 : Int(heads[slot])
                previous[index] = heads[slot]
                heads[slot] = Int32(truncatingIfNeeded: index)
                var best = max(3, Int(max(lengths[place], lengths[place + 1], lengths[place + 2], lengths[place + 3])))
                var steps = 0
                while best < limit, candidate >= 0, index - candidate <= farthest, steps < 8 {
                    if values[candidate + best] == values[index + best], values[candidate] == values[index] {
                        var length = 0
                        while length < limit, values[candidate + length] == values[index + length] { length += 1 }
                        if length > best {
                            best = length
                            lengths[place + 4] = UInt16(truncatingIfNeeded: length)
                            far[index] = Int32(truncatingIfNeeded: index - candidate)
                        }
                    }
                    candidate = Int(previous[candidate])
                    steps += 1
                }
                index += 1
            }
            (self.distances, self.lengths, self.far) = (distances, lengths, far)
        }

        func distance(_ place: Int, at index: Int) -> Int { place < 4 ? distances[place] : Int(far[index]) }

        func greedyTokens(_ values: [UInt8]) -> [Token] {
            var tokens = [Token](), index = 0
            while index < values.count {
                var best = (length: 2, place: 0), place = 0
                while place < 5 {
                    let length = Int(lengths[index * 5 + place])
                    if length > best.length { best = (length, place) }
                    place += 1
                }
                let isCopy = best.length > 2
                tokens.append(isCopy ? .copy(length: best.length, distance: distance(best.place, at: index)) : .literal(values[index]))
                index += isCopy ? best.length : 1
            }
            return tokens
        }
    }

    private struct Prices {
        let literals: [Float]
        let lengths: [(length: Int, price: Float)]
        private let distances: [Float]

        init(_ tokens: [Token], width: Int) {
            let (literals, distances) = frequencies(tokens, width: width)
            func prices(_ frequencies: [Int]) -> [Float] {
                let total = log2(Float(max(1, frequencies.reduce(0, +))))
                return frequencies.map { $0 > 0 ? total - log2(Float($0)) : total + 2 }
            }
            let prices = (prices(literals), prices(distances))
            (self.literals, self.distances) = prices
            lengths = (0 ..< 24).map { code in
                let bits = max(0, (code - 2) / 2)
                return (code < 4 ? code + 1 : (3 + code % 2) << bits, prices.0[256 + code] + Float(bits))
            }
        }

        func pricesByLength(upTo longest: Int) -> [Float] {
            var table = [Float](repeating: 0, count: longest + 1), length = 1
            for (part, price) in lengths {
                while length <= min(part, longest) {
                    table[length] = price
                    length += 1
                }
            }
            return table
        }

        func price(distance: Int, width: Int) -> Float {
            let (code, bits, _) = prefix(distanceCode(distance, width: width))
            return distances[code] + Float(bits)
        }
    }

    private static func cheapestTokens(_ values: [UInt8], width: Int, _ matches: Matches, _ prices: Prices) -> [Token] {
        let count = values.count, nearbyPrices = matches.distances.map { prices.price(distance: $0, width: width) }
        let lengthPrices = prices.pricesByLength(upTo: min(longest, count)), literalPrices = prices.literals, partPrices = prices.lengths, lengths = matches.lengths
        var totals = [Float](repeating: .infinity, count: count + 1), steps = [Int32](repeating: 1 << 3, count: count + 1)
        totals[0] = 0
        var index = 0, farDistance = 0, farPrice: Float = 0
        while index < count {
            let total = totals[index], literal = total + literalPrices[Int(values[index])]
            if literal < totals[index &+ 1] { (totals[index &+ 1], steps[index &+ 1]) = (literal, 1 << 3) }
            var entry = index &* 5, place = 0
            while place < 5 {
                let length = Int(lengths[entry])
                if length > 1 {
                    if place == 4, Int(matches.far[index]) != farDistance {
                        farDistance = Int(matches.far[index])
                        farPrice = prices.price(distance: farDistance, width: width)
                    }
                    let start = total + (place < 4 ? nearbyPrices[place] : farPrice)
                    let whole = start + lengthPrices[length], end = index &+ length
                    if whole < totals[end] { (totals[end], steps[end]) = (whole, Int32(truncatingIfNeeded: length << 3 | (place &+ 1))) }
                    if index == 0 || lengths[entry &- 5] < length {
                        for (part, price) in partPrices {
                            guard part < length else { break }
                            let end = index &+ part
                            if part > 1, start + price < totals[end] { (totals[end], steps[end]) = (start + price, Int32(truncatingIfNeeded: part << 3 | (place &+ 1))) }
                        }
                    }
                }
                entry &+= 1
                place &+= 1
            }
            index &+= 1
        }
        var tokens = [Token]()
        while index > 0 {
            let length = Int(steps[index] >> 3), place = Int(steps[index] & 7) - 1
            index -= length
            tokens.append(place < 0 ? .literal(values[index]) : .copy(length: length, distance: matches.distance(place, at: index)))
        }
        return tokens.reversed()
    }

    private static func frequencies(_ tokens: [Token], width: Int) -> (literals: [Int], distances: [Int]) {
        var literals = [Int](repeating: 0, count: 256 + 24), distances = [Int](repeating: 0, count: 40)
        for token in tokens {
            switch token {
            case let .literal(value): literals[Int(value)] += 1
            case let .copy(length, distance):
                literals[256 + prefix(length).code] += 1
                distances[prefix(distanceCode(distance, width: width)).code] += 1
            }
        }
        return (literals, distances)
    }

    private static func distanceCode(_ distance: Int, width: Int) -> Int {
        let rows = distance / width, rest = distance % width
        if rest <= 8, rows < 8, nearbyCodes[rows * 16 + 8 - rest] > 0 { return Int(nearbyCodes[rows * 16 + 8 - rest]) }
        if rest > width - 8, rows < 7, nearbyCodes[(rows + 1) * 16 + 8 + width - rest] > 0 { return Int(nearbyCodes[(rows + 1) * 16 + 8 + width - rest]) }
        return distance + 120
    }

    private static func prefix(_ value: Int) -> (code: Int, bits: Int, extra: Int) {
        let value = value - 1
        guard value >= 4 else { return (value, 0, 0) }
        let bits = Int.bitWidth - 2 - value.leadingZeroBitCount
        return (2 * bits + 2 + value >> bits & 1, bits, value & (1 << bits - 1))
    }

    private static func write(_ tokens: [Token], width: Int, isWhole: Bool, to writer: inout BitWriter) {
        let (literals, distances) = frequencies(tokens, width: width)
        writer.put(0, isWhole ? 2 : 1)
        let literalCode = Code(literals), distanceCode = Code(distances), unused = [Int](repeating: 0, count: 256)
        write(literalCode, of: literals, to: &writer)
        for _ in 0 ..< 3 { write(Code(unused), of: unused, to: &writer) }
        write(distanceCode, of: distances, to: &writer)
        for token in tokens {
            switch token {
            case let .literal(value): literalCode.write(Int(value), to: &writer)
            case let .copy(length, distance):
                let (lengthPrefix, distancePrefix) = (prefix(length), prefix(self.distanceCode(distance, width: width)))
                literalCode.write(256 + lengthPrefix.code, to: &writer)
                writer.put(lengthPrefix.extra, lengthPrefix.bits)
                distanceCode.write(distancePrefix.code, to: &writer)
                writer.put(distancePrefix.extra, distancePrefix.bits)
            }
        }
    }

    private static func write(_ code: Code, of frequencies: [Int], to writer: inout BitWriter) {
        let used = frequencies.indices.filter { frequencies[$0] > 0 }
        if used.count <= 2, used.allSatisfy({ $0 < 256 }) {
            writer.put(1, 1)
            writer.put(max(0, used.count - 1), 1)
            let first = used.first ?? 0
            writer.put(first < 2 ? 0 : 1, 1)
            writer.put(first, first < 2 ? 1 : 8)
            if used.count == 2 { writer.put(used[1], 8) }
            return
        }
        let runs = self.runs(code.lengths)
        var counts = [Int](repeating: 0, count: 19)
        for run in runs { counts[run.symbol] += 1 }
        let lengthCode = Code(counts, limit: 7), order = [17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]
        let isSingle = counts.lazy.filter { $0 > 0 }.count == 1
        let lengths = order.map { isSingle ? (counts[$0] > 0 ? 1 : 0) : Int(lengthCode.lengths[$0]) }
        let written = max(4, (lengths.lastIndex { $0 > 0 } ?? 0) + 1)
        writer.put(0, 1)
        writer.put(written - 4, 4)
        for length in lengths[..<written] { writer.put(length, 3) }
        writer.put(0, 1)
        for run in runs {
            lengthCode.write(run.symbol, to: &writer)
            writer.put(run.extra, run.bits)
        }
    }

    private static func runs(_ lengths: [UInt8]) -> [(symbol: Int, extra: Int, bits: Int)] {
        var runs = [(symbol: Int, extra: Int, bits: Int)](), index = 0
        while index < lengths.count {
            let length = lengths[index], end = lengths[index...].firstIndex { $0 != length } ?? lengths.count
            if length > 0 {
                runs.append((Int(length), 0, 0))
                index += 1
            }
            while index < end {
                let count = end - index, repeats = min(count, length > 0 ? 6 : 138)
                switch (count, length) {
                case (..<3, _): runs += [(symbol: Int, extra: Int, bits: Int)](repeating: (Int(length), 0, 0), count: count)
                case (_, 1...): runs.append((16, repeats - 3, 2))
                case (3 ... 10, _): runs.append((17, repeats - 3, 3))
                default: runs.append((18, repeats - 11, 7))
                }
                index += count < 3 ? count : repeats
            }
        }
        return runs
    }
}

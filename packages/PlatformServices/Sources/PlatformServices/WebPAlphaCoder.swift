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

    @inline(__always) private static func prediction(_ filter: Int, _ left: Int32, _ above: Int32, _ corner: Int32) -> Int32 {
        filter == 1 ? left : filter == 2 ? above : max(0, min(255, left + above - corner))
    }

    private static func apply(_ filter: Int, to alpha: [UInt8], width: Int) -> [UInt8] {
        guard filter > 0 else { return alpha }
        var result = alpha
        for index in 1 ..< min(width, alpha.count) { result[index] = alpha[index] &- alpha[index - 1] }
        for start in stride(from: width, to: alpha.count, by: width) {
            var corner = alpha[start - width], left = alpha[start]
            result[start] = left &- corner
            for index in start + 1 ..< start + width {
                let value = alpha[index], above = alpha[index - width]
                result[index] = value &- UInt8(truncatingIfNeeded: prediction(filter, Int32(left), Int32(above), Int32(corner)))
                (left, corner) = (value, above)
            }
        }
        return result
    }

    private static func bestFilter(_ alpha: [UInt8], width: Int, height: Int) -> Int {
        var used = SIMD4<UInt32>.zero
        for y in stride(from: 2, to: height - 1, by: 2) {
            var mean = Int32(alpha[y * width])
            for index in stride(from: y * width + 2, to: (y + 1) * width - 1, by: 2) {
                let value = Int32(alpha[index]), left = Int32(alpha[index - 1]), above = Int32(alpha[index - width]), corner = Int32(alpha[index - width - 1])
                let slopes = SIMD4(repeating: value) &- SIMD4(mean, left, above, prediction(3, left, above, corner)), signs = slopes &>> 31
                used |= 1 &<< SIMD4<UInt32>(truncatingIfNeeded: ((slopes ^ signs) &- signs) &>> 4)
                mean = (3 * mean + value + 2) >> 2
            }
        }
        let scores = (0 ..< 4).map { filter in (0 ..< 16).reduce(0) { $0 + (used[filter] >> $1 & 1 == 1 ? $1 : 0) } }
        return scores.indices.min { scores[$0] < scores[$1] } ?? 0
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
        return cheapestTokens(values, width: width, matches, Prices(matches.greedyTokens(values), width: width, upTo: min(longest, values.count)))
    }

    private struct FarCopy: Equatable {
        private var packed: UInt32 = 0

        init() {}

        @inline(__always) init(length: Int, distance: Int) { packed = UInt32(truncatingIfNeeded: length << 20 | distance) }

        @inline(__always) var length: Int { Int(packed >> 20) }
        @inline(__always) var distance: Int { Int(packed & (1 << 20 - 1)) }
    }

    private struct Matches {
        let distances: [Int]
        private(set) var nearby: [SIMD4<UInt16>]
        private(set) var far: [FarCopy]

        init(_ values: [UInt8], width: Int) {
            distances = [1, width, width + 1, max(1, width - 1)]
            nearby = Self.runs(values, distances)
            far = Self.farCopies(values, nearby)
        }

        private static func runs(_ values: [UInt8], _ distances: [Int]) -> [SIMD4<UInt16>] {
            let (row, slant, next) = (distances[1], distances[2], distances[3]), longest = SIMD4(repeating: UInt16(WebPAlphaCoder.longest))
            var enabled = SIMD4<UInt16>.zero
            for place in 0 ..< 4 where distances.firstIndex(of: distances[place]) == place { enabled[place] = .max }
            var runs = [SIMD4<UInt16>](repeating: .zero, count: values.count), run = SIMD4<UInt16>.zero
            @inline(__always) func extended(_ run: SIMD4<UInt16>, _ value: UInt8, _ others: SIMD4<UInt8>, _ allowed: SIMD4<UInt16>) -> SIMD4<UInt16> {
                let slopes = SIMD4<UInt16>(truncatingIfNeeded: SIMD4(repeating: value) ^ others)
                return pointwiseMin(run &+ 1, longest) & (0 &- ((slopes &- 1) &>> 15)) & allowed
            }
            for index in stride(from: values.count - 1, through: slant, by: -1) {
                run = extended(run, values[index], SIMD4(values[index - 1], values[index - row], values[index - slant], values[index - next]), enabled)
                runs[index] = run
            }
            for index in stride(from: min(slant, values.count) - 1, through: 0, by: -1) {
                var others = SIMD4<UInt8>.zero, allowed = SIMD4<UInt16>.zero
                for place in 0 ..< 4 where distances[place] <= index { (others[place], allowed[place]) = (values[index - distances[place]], enabled[place]) }
                run = extended(run, values[index], others, allowed)
                runs[index] = run
            }
            return runs
        }

        private static func farCopies(_ values: [UInt8], _ nearby: [SIMD4<UInt16>]) -> [FarCopy] {
            let count = values.count
            var far = [FarCopy](repeating: FarCopy(), count: count)
            guard count > 3 else { return far }
            var heads = [Int32](repeating: -1, count: 1 << 14), previous = [Int32](repeating: -1, count: count)
            var word = UInt32(values[0]) << 8 | UInt32(values[1]) << 16 | UInt32(values[2]) << 24
            var flat = 0
            for index in 0 ..< count - 3 {
                word = word >> 8 | UInt32(values[index + 3]) << 24
                let slot = Int((word &* 0x9E37_79B1) >> 18), limit = min(256, count - index), runs = nearby[index]
                var candidate = Int(heads[slot])
                (previous[index], heads[slot]) = (Int32(truncatingIfNeeded: candidate), Int32(truncatingIfNeeded: index))
                var best = Int(max(3, max(max(runs.x, runs.y), max(runs.z, runs.w))))
                let isInsideRun = flat >= 8 && runs.x >= 4
                flat = index > 0 && values[index] == values[index - 1] ? flat + 1 : 1
                guard best < limit, !isInsideRun else { continue }
                var wanted = values[index + best], steps = 0
                while candidate >= 0, index - candidate <= farthest, steps < 8 {
                    if values[candidate + best] == wanted, values[candidate] == UInt8(truncatingIfNeeded: word) {
                        var length = 1
                        while length < limit, values[candidate + length] == values[index + length] { length += 1 }
                        if length > best {
                            best = length
                            far[index] = FarCopy(length: length, distance: index - candidate)
                            guard best < limit else { break }
                            wanted = values[index + best]
                        }
                    }
                    candidate = Int(previous[candidate])
                    steps += 1
                }
            }
            return far
        }

        func distance(_ place: Int, at index: Int) -> Int { place < 4 ? distances[place] : far[index].distance }

        func greedyTokens(_ values: [UInt8]) -> [Token] {
            var tokens = [Token](), index = 0
            while index < values.count {
                var best = (length: 2, place: 0)
                let runs = nearby[index]
                for place in 0 ..< 4 where Int(runs[place]) > best.length { best = (Int(runs[place]), place) }
                if far[index].length > best.length { best = (far[index].length, 4) }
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
        let wholeLengths: [Float]
        private let distances: [Float]

        init(_ tokens: [Token], width: Int, upTo longest: Int) {
            let (literals, distances) = frequencies(tokens, width: width)
            func prices(_ frequencies: [Int]) -> [Float] {
                let total = log2(Float(max(1, frequencies.reduce(0, +))))
                return frequencies.map { $0 > 0 ? total - log2(Float($0)) : total + 2 }
            }
            let prices = (prices(literals), prices(distances))
            (self.literals, self.distances) = prices
            lengths = (1 ..< 24).map { code in
                let bits = max(0, (code - 2) / 2)
                return (code < 4 ? code + 1 : (3 + code % 2) << bits, prices.0[256 + code] + Float(bits))
            }
            wholeLengths = (0 ... longest).map { length in
                let (code, bits, _) = prefix(max(1, length))
                return prices.0[256 + code] + Float(bits)
            }
        }

        @inline(__always) func copy(_ place: Int, _ length: Int, _ previous: Int, from index: Int, _ start: Float, _ steps: inout [Step]) {
            steps[index + length].improve(start + wholeLengths[length], length, place)
            guard previous < length else { return }
            for (part, price) in lengths {
                guard part < length else { break }
                steps[index + part].improve(start + price, part, place)
            }
        }

        func price(distance: Int, width: Int) -> Float {
            let (code, bits, _) = prefix(distanceCode(distance, width: width))
            return distances[code] + Float(bits)
        }
    }

    private struct Step {
        var total = Float.infinity
        private var packed: UInt32 = 0

        @inline(__always) var length: Int { Int(packed >> 3) }
        @inline(__always) var place: Int { Int(packed & 7) - 1 }

        @inline(__always) mutating func improve(_ total: Float, _ length: Int, _ place: Int) {
            if total < self.total { (self.total, packed) = (total, UInt32(truncatingIfNeeded: length << 3 | (place + 1))) }
        }
    }

    private static func cheapestTokens(_ values: [UInt8], width: Int, _ matches: Matches, _ prices: Prices) -> [Token] {
        let count = values.count, distances = matches.distances.map { prices.price(distance: $0, width: width) }
        let nearbyPrices = SIMD4(distances[0], distances[1], distances[2], distances[3])
        let literals = prices.literals
        var steps = [Step](repeating: Step(), count: count + 1), before = SIMD4<UInt16>.zero, farBefore = 0
        var farDistance = 0, farPrice: Float = 0
        steps[0].total = 0
        for index in 0 ..< count {
            let total = steps[index].total, nearby = matches.nearby[index], far = matches.far[index]
            let starts = nearbyPrices + total
            steps[index + 1].improve(total + literals[Int(values[index])], 1, -1)
            if nearby.x > 1 { prices.copy(0, Int(nearby.x), Int(before.x), from: index, starts.x, &steps) }
            if nearby.y > 1 { prices.copy(1, Int(nearby.y), Int(before.y), from: index, starts.y, &steps) }
            if nearby.z > 1 { prices.copy(2, Int(nearby.z), Int(before.z), from: index, starts.z, &steps) }
            if nearby.w > 1 { prices.copy(3, Int(nearby.w), Int(before.w), from: index, starts.w, &steps) }
            if far.length > 1 {
                if far.distance != farDistance { (farDistance, farPrice) = (far.distance, prices.price(distance: far.distance, width: width)) }
                prices.copy(4, far.length, farBefore, from: index, total + farPrice, &steps)
            }
            (before, farBefore) = (nearby, far.length)
        }
        var tokens = [Token](), index = count
        while index > 0 {
            let length = steps[index].length, place = steps[index].place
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

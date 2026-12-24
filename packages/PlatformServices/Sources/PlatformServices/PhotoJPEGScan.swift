import Foundation

struct PhotoJPEGScan {
    private static let plain = 512

    private var tokens: [UInt32] = []
    private var counts = [Int](repeating: 0, count: 512)
    private var run = 0
    private var corrections: [UInt32] = []
    private var correctionCount = 0
    private var bytes: [UInt8] = []

    private mutating func add(_ symbol: Int, _ value: Int32 = 0, _ length: Int = 0) {
        counts[symbol] += 1
        tokens.append(Self.token(symbol, value, length))
    }

    private static func token(_ symbol: Int, _ value: Int32, _ length: Int) -> UInt32 {
        UInt32(truncatingIfNeeded: symbol) << 21 | UInt32(truncatingIfNeeded: length) << 16 | UInt32(truncatingIfNeeded: value) & (1 << UInt32(truncatingIfNeeded: length) - 1)
    }

    private static func split(_ bits: UInt64, _ count: Int, into target: inout [UInt32]) {
        var rest = count
        while rest > 0 {
            let length = min(16, rest)
            rest -= length
            target.append(token(plain, Int32(truncatingIfNeeded: bits >> UInt64(rest)), length))
        }
    }

    mutating func flushRun() {
        guard run > 0 else { return }
        let length = Int.bitWidth - 1 - run.leadingZeroBitCount
        add(length << 4, Int32(truncatingIfNeeded: run), length)
        run = 0
        tokens.append(contentsOf: corrections)
        corrections.removeAll(keepingCapacity: true)
        correctionCount = 0
    }

    private static func eachAverage(luma: PhotoJPEGPlane, blue: PhotoJPEGPlane, red: PhotoJPEGPlane, _ body: (Int, Int32) -> Void) {
        for row in 0 ..< blue.rows {
            for column in 0 ..< blue.columns {
                for part in 0 ..< 4 { body(0, luma.average(column: column * 2 + part % 2, row: row * 2 + part / 2)) }
                body(1, blue.average(column: column, row: row))
                body(2, red.average(column: column, row: row))
            }
        }
    }

    mutating func addAverages(luma: PhotoJPEGPlane, blue: PhotoJPEGPlane, red: PhotoJPEGPlane) {
        var previous = SIMD3<Int32>()
        Self.eachAverage(luma: luma, blue: blue, red: red) { component, value in
            let level = value >> 1, change = level - previous[component]
            previous[component] = level
            let length = Int32.bitWidth - abs(change).leadingZeroBitCount
            add((component == 0 ? 0 : 256) + length, change < 0 ? change - 1 : change, length)
        }
    }

    mutating func refineAverages(luma: PhotoJPEGPlane, blue: PhotoJPEGPlane, red: PhotoJPEGPlane) {
        Self.eachAverage(luma: luma, blue: blue, red: red) { _, value in
            tokens.append(Self.token(Self.plain, value, 1))
        }
    }

    @_optimize(speed)
    mutating func addCoefficients(of plane: PhotoJPEGPlane, block: Int, from first: Int, through last: Int, shift: Int) {
        var rest = plane.present[block][shift] & Self.range(first, last)
        var previous = first - 1
        if rest != 0 { flushRun() }
        while rest != 0 {
            let position = rest.trailingZeroBitCount
            rest &= rest - 1
            var zeros = position - previous - 1
            while zeros > 15 {
                add(0xf0)
                zeros -= 16
            }
            let value = Int32(plane.coefficients[block * 64 + position])
            let level = abs(value) >> Int32(shift)
            let length = Int32.bitWidth - level.leadingZeroBitCount
            add(zeros << 4 | length, value < 0 ? ~level : level, length)
            previous = position
        }
        guard previous < last else { return }
        run += 1
        if run == 0x7fff { flushRun() }
    }

    @_optimize(speed)
    mutating func refineCoefficients(of plane: PhotoJPEGPlane, block: Int, from first: Int, through last: Int, shift: Int) {
        let range = Self.range(first, last)
        var rest = plane.present[block][shift] & range
        let fresh = rest & ~plane.present[block][shift + 1]
        let lastFresh = 63 - fresh.leadingZeroBitCount
        var previous = first - 1, zeros = 0, bits: UInt64 = 0, count = 0
        while rest != 0 {
            let position = rest.trailingZeroBitCount
            rest &= rest - 1
            zeros += position - previous - 1
            previous = position
            while zeros > 15, position <= lastFresh {
                flushRun()
                add(0xf0)
                zeros -= 16
                Self.split(bits, count, into: &tokens)
                (bits, count) = (0, 0)
            }
            let value = Int32(plane.coefficients[block * 64 + position])
            if fresh >> UInt64(position) & 1 == 0 {
                bits = bits << 1 | UInt64(truncatingIfNeeded: abs(value) >> Int32(shift) & 1)
                count += 1
                continue
            }
            flushRun()
            add(zeros << 4 | 1, value < 0 ? 0 : 1, 1)
            Self.split(bits, count, into: &tokens)
            (zeros, bits, count) = (0, 0, 0)
        }
        guard zeros > 0 || count > 0 || previous < last else { return }
        run += 1
        Self.split(bits, count, into: &corrections)
        correctionCount += count
        if run == 0x7fff || correctionCount > 937 { flushRun() }
    }

    private static func range(_ first: Int, _ last: Int) -> UInt64 {
        UInt64.max >> UInt64(63 - last) & UInt64.max << UInt64(first)
    }

    func table(_ source: Int, id: UInt8) -> JPEGEncodingTables.Huffman {
        Self.table(Array(counts[source * 256 ..< source * 256 + 256]), id: id)
    }

    static func table(_ counts: [Int], id: UInt8) -> JPEGEncodingTables.Huffman {
        var weights = counts.enumerated().compactMap { $0.element > 0 ? (symbols: [$0.offset], weight: $0.element) : nil }
        weights.append((symbols: [256], weight: 1))
        var lengths = [Int](repeating: 0, count: 257)
        while weights.count > 1 {
            var least = 0, next = -1
            for index in 1 ..< weights.count {
                if weights[index].weight <= weights[least].weight {
                    next = least
                    least = index
                } else if next < 0 || weights[index].weight <= weights[next].weight {
                    next = index
                }
            }
            for symbol in weights[least].symbols + weights[next].symbols { lengths[symbol] += 1 }
            weights[least].symbols += weights[next].symbols
            weights[least].weight += weights[next].weight
            weights.remove(at: next)
        }
        var amounts = [Int](repeating: 0, count: 258)
        for length in lengths where length > 0 { amounts[length] += 1 }
        for length in stride(from: 257, to: 16, by: -1) {
            while amounts[length] > 0 {
                var shorter = length - 2
                while amounts[shorter] == 0 { shorter -= 1 }
                amounts[length] -= 2
                amounts[length - 1] += 1
                amounts[shorter + 1] += 2
                amounts[shorter] -= 1
            }
        }
        if let longest = (1 ... 16).last(where: { amounts[$0] > 0 }) { amounts[longest] -= 1 }
        let symbols = counts.indices.filter { lengths[$0] > 0 }.sorted { (lengths[$0], $0) < (lengths[$1], $1) }
        return JPEGEncodingTables.Huffman(id, amounts[1 ... 16].map { UInt8($0) }, symbols.map { UInt8($0) })
    }

    @_optimize(speed)
    mutating func write(_ tables: [JPEGEncodingTables.Huffman], to file: inout Data) {
        var codes = [UInt64](repeating: 0, count: Self.plain + 1)
        for (source, table) in tables.enumerated() {
            var code: UInt64 = 0, index = 17
            for length in 1 ... 16 {
                for _ in 0 ..< table.definition[length] {
                    codes[source * 256 + Int(table.definition[index])] = code << 8 | UInt64(length)
                    code += 1
                    index += 1
                }
                code <<= 1
            }
        }
        var buffer: UInt64 = 0, pending: UInt64 = 0
        for token in tokens {
            let code = codes[Int(token >> 21)], length = UInt64(token >> 16 & 31)
            buffer = (buffer << (code & 255) | code >> 8) << length | UInt64(token & 0xffff)
            pending += code & 255 + length
            guard pending >= 32 else { continue }
            pending -= 32
            append(UInt32(truncatingIfNeeded: buffer >> pending))
        }
        let padding = (8 - pending % 8) % 8
        buffer = buffer << padding | (1 << padding - 1)
        pending += padding
        while pending > 0 {
            pending -= 8
            append(UInt8(truncatingIfNeeded: buffer >> pending))
        }
        file.append(contentsOf: bytes)
        bytes.removeAll(keepingCapacity: true)
        tokens.removeAll(keepingCapacity: true)
        counts = [Int](repeating: 0, count: 512)
    }

    private mutating func append(_ byte: UInt8) {
        bytes.append(byte)
        if byte == 0xff { bytes.append(0) }
    }

    private mutating func append(_ word: UInt32) {
        let parts = (UInt8(truncatingIfNeeded: word >> 24), UInt8(truncatingIfNeeded: word >> 16), UInt8(truncatingIfNeeded: word >> 8), UInt8(truncatingIfNeeded: word))
        if (~word &- 0x0101_0101) & word & 0x8080_8080 != 0 {
            append(parts.0)
            append(parts.1)
            append(parts.2)
            append(parts.3)
        } else {
            bytes.append(parts.0)
            bytes.append(parts.1)
            bytes.append(parts.2)
            bytes.append(parts.3)
        }
    }
}

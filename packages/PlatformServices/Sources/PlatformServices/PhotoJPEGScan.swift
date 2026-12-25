import Foundation

struct PhotoJPEGScan {
    private static let plain = 512

    private var parts: [[UInt32]] = []
    private var counts = [Int](repeating: 0, count: plain + 1)
    private var run = Run()

    private struct Run {
        var blocks = 0
        var tokens: [UInt32] = []
        var bits: UInt64 = 0
        var bitCount = 0
    }

    static func buffer(columns: Int) -> [UInt32] { [UInt32](repeating: 0, count: columns * 72 + 256) }

    @inline(__always)
    private static func token(_ symbol: Int, _ value: UInt32, _ length: Int) -> UInt32 {
        UInt32(truncatingIfNeeded: symbol) << 21 | UInt32(truncatingIfNeeded: length) << 16 | value
    }

    @inline(__always)
    private static func put(_ token: UInt32, to buffer: inout [UInt32], _ used: inout Int) {
        buffer[used] = token
        used += 1
    }

    @inline(__always)
    private static func split(_ bits: UInt64, _ count: Int, to buffer: inout [UInt32], _ used: inout Int) {
        var rest = count
        while rest > 0 {
            let length = min(16, rest)
            rest -= length
            put(token(plain, UInt32(truncatingIfNeeded: bits >> UInt64(rest) & (1 << UInt64(length) - 1)), length), to: &buffer, &used)
        }
    }

    @inline(never)
    private static func put(_ positions: UInt64, after first: Int, _ sign: UInt32, _ bits: UInt64, _ count: Int, to buffer: inout [UInt32], _ used: inout Int) {
        var rest = positions, previous = first, zeros = 0, left = count, waiting = 0
        while rest != 0 {
            let position = rest.trailingZeroBitCount
            rest &= rest - 1
            zeros += position - previous - 1
            previous = position
            while zeros > 15 {
                put(token(0xf0, 0, 0), to: &buffer, &used)
                zeros -= 16
                split(bits >> UInt64(left), waiting, to: &buffer, &used)
                waiting = 0
            }
            guard rest != 0 else { break }
            waiting += 1
            left -= 1
        }
        put(token(zeros << 4 | 1, sign, 1), to: &buffer, &used)
        split(bits, waiting, to: &buffer, &used)
    }

    @inline(__always)
    private static func runToken(_ blocks: Int) -> UInt32 {
        let length = Int.bitWidth - 1 - blocks.leadingZeroBitCount
        return token(length << 4, UInt32(truncatingIfNeeded: blocks) & (1 << UInt32(length) - 1), length)
    }

    @inline(__always)
    private static func endRun(_ blocks: inout Int, _ bits: UInt64, _ count: inout Int, at start: Int, in buffer: inout [UInt32], _ used: inout Int) {
        buffer[start] = runToken(blocks)
        split(bits, count % 16, to: &buffer, &used)
        (blocks, count) = (0, 0)
    }

    mutating func flushRun() {
        guard run.blocks > 0 else { return }
        var buffer = run.tokens + [0], used = run.tokens.count
        buffer[0] = Self.runToken(run.blocks)
        Self.split(run.bits, run.bitCount % 16, to: &buffer, &used)
        keep(buffer, used)
        run = Run()
    }

    @_optimize(speed)
    private mutating func keep(_ buffer: [UInt32], _ used: Int) {
        guard used > 0 else { return }
        for index in 0 ..< used { counts[Int(buffer[index] >> 21)] += 1 }
        parts.append(Array(buffer[0 ..< used]))
    }

    private mutating func finish(_ buffer: [UInt32], _ used: Int, runStart: Int, blocks: Int, bits: UInt64, bitCount: Int) {
        run = blocks > 0 ? Run(blocks: blocks, tokens: Array(buffer[runStart ..< used]), bits: bits, bitCount: bitCount) : Run()
        keep(buffer, blocks > 0 ? runStart : used)
    }

    @_optimize(speed)
    mutating func addAverages(luma: PhotoJPEGPlane, blue: PhotoJPEGPlane, red: PhotoJPEGPlane, buffer: inout [UInt32]) {
        var previous = SIMD3<Int32>()
        for row in 0 ..< blue.rows {
            var used = 0
            for column in 0 ..< blue.columns {
                for part in 0 ..< 6 {
                    let component = max(0, part - 3)
                    let level = Self.average(luma, blue, red, column, row, part) >> 1, change = level - previous[component]
                    previous[component] = level
                    let length = Int32.bitWidth - abs(change).leadingZeroBitCount
                    let value = UInt32(bitPattern: change < 0 ? change - 1 : change) & (1 << UInt32(length) - 1)
                    Self.put(Self.token((component == 0 ? 0 : 256) + length, value, length), to: &buffer, &used)
                }
            }
            keep(buffer, used)
        }
    }

    @_optimize(speed)
    mutating func refineAverages(luma: PhotoJPEGPlane, blue: PhotoJPEGPlane, red: PhotoJPEGPlane, buffer: inout [UInt32]) {
        for row in 0 ..< blue.rows {
            for column in 0 ..< blue.columns {
                var bits: UInt32 = 0
                for part in 0 ..< 6 { bits = bits << 1 | UInt32(bitPattern: Self.average(luma, blue, red, column, row, part) & 1) }
                buffer[column] = Self.token(Self.plain, bits, 6)
            }
            keep(buffer, blue.columns)
        }
    }

    @inline(__always)
    private static func average(_ luma: PhotoJPEGPlane, _ blue: PhotoJPEGPlane, _ red: PhotoJPEGPlane, _ column: Int, _ row: Int, _ part: Int) -> Int32 {
        if part < 4 { return luma.average(column: column * 2 + part % 2, row: row * 2 + part / 2) }
        return part == 4 ? blue.average(column: column, row: row) : red.average(column: column, row: row)
    }

    @_optimize(speed)
    mutating func addCoefficients(of plane: PhotoJPEGPlane, from first: Int, through last: Int, shift: Int, buffer: inout [UInt32]) {
        let levels = plane.levels, present = plane.present, range = Self.range(first, last), down = UInt32(truncatingIfNeeded: shift + 1)
        var used = run.blocks > 0 ? 1 : 0, runStart = 0, blocks = run.blocks
        for block in 0 ..< plane.columns {
            var rest = present[block * 4 + shift] & range, previous = first - 1
            if rest != 0, blocks > 0 {
                buffer[runStart] = Self.runToken(blocks)
                blocks = 0
            }
            while rest != 0 {
                let position = rest.trailingZeroBitCount
                rest &= rest - 1
                var zeros = position - previous - 1
                previous = position
                while zeros > 15 {
                    Self.put(Self.token(0xf0, 0, 0), to: &buffer, &used)
                    zeros -= 16
                }
                let packed = UInt32(levels[block * 64 + position]), level = packed &>> down
                let length = UInt32.bitWidth - level.leadingZeroBitCount
                let mask = 1 &<< UInt32(truncatingIfNeeded: length) &- 1
                Self.put(Self.token(zeros << 4 | length, (level ^ (0 &- packed & 1)) & mask, length), to: &buffer, &used)
            }
            guard previous < last else { continue }
            if blocks == 0 {
                runStart = used
                used += 1
            }
            blocks += 1
            guard blocks == 0x7fff else { continue }
            buffer[runStart] = Self.runToken(blocks)
            blocks = 0
        }
        finish(buffer, used, runStart: runStart, blocks: blocks, bits: 0, bitCount: 0)
    }

    @_optimize(speed)
    mutating func refineCoefficients(of plane: PhotoJPEGPlane, from first: Int, through last: Int, shift: Int, buffer: inout [UInt32]) {
        let levels = plane.levels, present = plane.present, range = Self.range(first, last), down = UInt16(truncatingIfNeeded: shift + 1)
        var used = 0, runStart = 0, blocks = run.blocks, held = run.bits, heldCount = run.bitCount
        for token in run.tokens { Self.put(token, to: &buffer, &used) }
        for block in 0 ..< plane.columns {
            let all = present[block * 4 + shift] & range, older = all & present[block * 4 + shift + 1]
            var fresh = all & ~older, rest = older, bits: UInt64 = 0, count = 0
            while rest != 0 {
                bits = bits << 1 | UInt64(levels[block * 64 + rest.trailingZeroBitCount] &>> down & 1)
                rest &= rest - 1
                count += 1
            }
            if fresh != 0, blocks > 0 { Self.endRun(&blocks, held, &heldCount, at: runStart, in: &buffer, &used) }
            var previous = first - 1, passed: UInt64 = 0
            while fresh != 0 {
                let position = fresh.trailingZeroBitCount, reached = fresh ^ (fresh - 1)
                let between = older & reached & ~passed, length = between.nonzeroBitCount
                let zeros = position - previous - 1 - length, sign = UInt32(~levels[block * 64 + position] & 1)
                count -= length
                if zeros < 16, length < 16 {
                    let value = UInt32(truncatingIfNeeded: bits &>> UInt64(truncatingIfNeeded: count)) & (1 &<< UInt32(truncatingIfNeeded: length) &- 1)
                    Self.put(Self.token(zeros << 4 | 1, sign &<< UInt32(truncatingIfNeeded: length) | value, length + 1), to: &buffer, &used)
                } else {
                    Self.put(between | 1 << UInt64(position), after: previous, sign, bits >> UInt64(count), length, to: &buffer, &used)
                }
                previous = position
                passed = reached
                fresh &= fresh - 1
            }
            guard count > 0 || all >> UInt64(last) == 0 else { continue }
            if blocks == 0 {
                runStart = used
                used += 1
            }
            blocks += 1
            var left = count
            while left > 0 {
                let length = min(left, 16 - heldCount % 16)
                left -= length
                held = held << UInt64(length) | bits >> UInt64(left) & (1 << UInt64(length) - 1)
                heldCount += length
                if heldCount % 16 == 0 { Self.put(Self.token(Self.plain, UInt32(truncatingIfNeeded: held & 0xffff), 16), to: &buffer, &used) }
            }
            if blocks == 0x7fff || heldCount > 937 { Self.endRun(&blocks, held, &heldCount, at: runStart, in: &buffer, &used) }
        }
        finish(buffer, used, runStart: runStart, blocks: blocks, bits: held, bitCount: heldCount)
    }

    @inline(__always)
    private static func range(_ first: Int, _ last: Int) -> UInt64 {
        UInt64.max >> UInt64(63 - last) & UInt64.max << UInt64(first)
    }

    func table(_ source: Int, id: UInt8) -> JPEGEncodingTables.Huffman {
        Self.table(Array(counts[source * 256 ..< source * 256 + 256]), id: id)
    }

    static func table(_ counts: [Int], id: UInt8) -> JPEGEncodingTables.Huffman {
        var parents = [Int](repeating: 0, count: 514), nodes = Array(0 ... 256)
        var order = counts.indices.filter { counts[$0] > 0 }.map { counts[$0] << 9 | (511 - $0) }
        order.append(1 << 9 | (511 - 256))
        order.sort(by: >)
        var next = 257
        while order.count > 1 {
            let least = order.removeLast(), other = order.removeLast()
            parents[nodes[511 - least & 511]] = next
            parents[nodes[511 - other & 511]] = next
            nodes[511 - least & 511] = next
            next += 1
            let merged = least + (other & ~511)
            var low = 0, high = order.count
            while low < high {
                let middle = (low + high) / 2
                if order[middle] > merged { low = middle + 1 } else { high = middle }
            }
            order.insert(merged, at: low)
        }
        var lengths = [Int](repeating: 0, count: 514)
        for node in stride(from: next - 2, through: 0, by: -1) where parents[node] > 0 { lengths[node] = lengths[parents[node]] + 1 }
        var amounts = [Int](repeating: 0, count: 258)
        for length in lengths[0 ... 256] where length > 0 { amounts[length] += 1 }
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
        let symbols = counts.indices.filter { lengths[$0] > 0 }.map { lengths[$0] << 8 | $0 }.sorted()
        return JPEGEncodingTables.Huffman(id, amounts[1 ... 16].map { UInt8($0) }, symbols.map { UInt8($0 & 255) })
    }

    @_optimize(speed)
    @inline(never)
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
        var bytes = [UInt8](repeating: 0, count: 1 << 12), filled = 0
        var buffer: UInt64 = 0, pending: UInt64 = 0
        for part in parts {
            for token in part {
                let code = codes[Int(token >> 21)], length = UInt64(token >> 16 & 31), size = (code & 255) + length
                buffer = buffer &<< size | (code &>> 8) &<< length | UInt64(token & 0xffff)
                pending += size
                guard pending >= 32 else { continue }
                pending -= 32
                Self.append(UInt32(truncatingIfNeeded: buffer &>> pending), to: &bytes, &filled)
                if filled > bytes.count - 8 {
                    file.append(contentsOf: bytes[0 ..< filled])
                    filled = 0
                }
            }
        }
        let padding = (8 - pending % 8) % 8
        buffer = buffer << padding | (1 << padding - 1)
        pending += padding
        while pending > 0 {
            pending -= 8
            Self.append(UInt8(truncatingIfNeeded: buffer >> pending), to: &bytes, &filled)
        }
        file.append(contentsOf: bytes[0 ..< filled])
        parts = []
    }

    @inline(__always)
    private static func append(_ byte: UInt8, to bytes: inout [UInt8], _ filled: inout Int) {
        bytes[filled] = byte
        filled += 1
        guard byte == 0xff else { return }
        bytes[filled] = 0
        filled += 1
    }

    @inline(__always)
    private static func append(_ word: UInt32, to bytes: inout [UInt8], _ filled: inout Int) {
        if (~word &- 0x0101_0101) & word & 0x8080_8080 != 0 {
            for shift: UInt32 in [24, 16, 8, 0] { append(UInt8(truncatingIfNeeded: word >> shift), to: &bytes, &filled) }
        } else {
            precondition(filled >= 0 && filled <= bytes.count - 4)
            bytes[filled] = UInt8(truncatingIfNeeded: word >> 24)
            bytes[filled &+ 1] = UInt8(truncatingIfNeeded: word >> 16)
            bytes[filled &+ 2] = UInt8(truncatingIfNeeded: word >> 8)
            bytes[filled &+ 3] = UInt8(truncatingIfNeeded: word)
            filled &+= 4
        }
    }
}

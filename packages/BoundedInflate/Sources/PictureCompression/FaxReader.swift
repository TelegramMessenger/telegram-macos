public struct FaxReader {
    public enum Layout: Equatable { case plain, lines(isCompared: Bool), compared }

    private enum Mode: UInt16 {
        case pass
        case horizontal
        case vertical
    }

    private static let whites = table(["00110101 000111 0111 1000 1011 1100 1110 1111 10011 10100 00111 01000 001000 000011 110100 110101 101010 101011 0100111 0001100 0001000 0010111 0000011 0000100 0101000 0101011 0010011 0100100 0011000 00000010 00000011 00011010 00011011 00010010 00010011 00010100 00010101 00010110 00010111 00101000 00101001 00101010 00101011 00101100 00101101 00000100 00000101 00001010 00001011 01010010 01010011 01010100 01010101 00100100 00100101 01011000 01011001 01011010 01011011 01001010 01001011 00110010 00110011 00110100",
                                      "11011 10010 010111 0110111 00110110 00110111 01100100 01100101 01101000 01100111 011001100 011001101 011010010 011010011 011010100 011010101 011010110 011010111 011011000 011011001 011011010 011011011 010011000 010011001 010011010 011000 010011011"])
    private static let blacks = table(["0000110111 010 11 10 011 0011 0010 00011 000101 000100 0000100 0000101 0000111 00000100 00000111 000011000 0000010111 0000011000 0000001000 00001100111 00001101000 00001101100 00000110111 00000101000 00000010111 00000011000 000011001010 000011001011 000011001100 000011001101 000001101000 000001101001 000001101010 000001101011 000011010010 000011010011 000011010100 000011010101 000011010110 000011010111 000001101100 000001101101 000011011010 000011011011 000001010100 000001010101 000001010110 000001010111 000001100100 000001100101 000001010010 000001010011 000000100100 000000110111 000000111000 000000100111 000000101000 000001011000 000001011001 000000101011 000000101100 000001011010 000001100110 000001100111",
                                      "0000001111 000011001000 000011001001 000001011011 000000110011 000000110100 000000110101 0000001101100 0000001101101 0000001001010 0000001001011 0000001001100 0000001001101 0000001110010 0000001110011 0000001110100 0000001110101 0000001110110 0000001110111 0000001010010 0000001010011 0000001010100 0000001010101 0000001011010 0000001011011 0000001100100 0000001100101"])
    private static let longRuns = "00000001000 00000001100 00000001101 000000010010 000000010011 000000010100 000000010101 000000010110 000000010111 000000011100 000000011101 000000011110 000000011111"

    private let source: [UInt8]
    private let width: Int
    private let last: Int
    private var end: Int
    private var position: Int
    private var hasLineEnds = false

    public var usedBytes: Int { min(last, position + 7) / 8 }

    public init(_ source: [UInt8], in range: Range<Int>, width: Int) {
        (self.source, self.width, position, end, last) = (source, width, range.lowerBound * 8, range.upperBound * 8, range.upperBound * 8)
    }

    private static func table(_ codes: [String]) -> [UInt16] {
        var table = [UInt16](repeating: 0, count: 1 << 13)
        let runs = codes[0].split(separator: " ").enumerated().map { ($0, $1) } + (codes[1] + " " + longRuns).split(separator: " ").enumerated().map { (64 * ($0 + 1), $1) }
        for (run, code) in runs {
            let shift = 13 - code.count, start = (Int(code, radix: 2) ?? 0) << shift
            for index in start ..< start + (1 << shift) { table[index] = UInt16(run << 4 | code.count) }
        }
        return table
    }

    private func peek(_ count: Int) -> Int {
        var value = 0
        for index in position / 8 ..< position / 8 + 3 { value = value << 8 | (index < end / 8 ? Int(source[index]) : 0) }
        return value >> (24 - position % 8 - count) & ((1 << count) - 1)
    }

    private mutating func run(isBlack: Bool) -> Int? {
        var total = 0
        while position < end {
            let entry = Int((isBlack ? Self.blacks : Self.whites)[peek(13)])
            guard entry != 0 else { return nil }
            position += entry & 15
            total = min(width + 1, total + entry / 16)
            if entry < 64 * 16 { return total }
        }
        return nil
    }

    private mutating func mode() -> (Mode, Int)? {
        let bits = peek(7)
        let (mode, offset, length): (Mode, Int, Int)
        switch bits {
        case 64...: (mode, offset, length) = (.vertical, 0, 1)
        case 48...: (mode, offset, length) = (.vertical, 1, 3)
        case 32...: (mode, offset, length) = (.vertical, -1, 3)
        case 16...: (mode, offset, length) = (.horizontal, 0, 3)
        case 8...: (mode, offset, length) = (.pass, 0, 4)
        case 6...: (mode, offset, length) = (.vertical, 2, 6)
        case 4...: (mode, offset, length) = (.vertical, -2, 6)
        case 3: (mode, offset, length) = (.vertical, 3, 7)
        case 2: (mode, offset, length) = (.vertical, -3, 7)
        default: return nil
        }
        guard position + length <= end else { return nil }
        position += length
        return (mode, offset)
    }

    private mutating func skipLineEnds(isCancelled: () -> Bool) -> Bool {
        var count = 0, steps = 0
        while position + 12 <= end, peek(11) == 0 || hasLineEnds && count == 0 {
            steps += 1
            if steps & 0xffff == 0, isCancelled() { return false }
            if peek(12) == 1 {
                position += 12
                count += 1
                hasLineEnds = true
                if count > 1 { return false }
            } else {
                position += 1
            }
        }
        return position < end && (count > 0 || !hasLineEnds)
    }

    private func append(_ edge: Int, to edges: inout [Int]) -> Bool {
        edges.append(edge)
        return edges.count <= (width + 31) / 32 * 64
    }

    private mutating func plainRow() -> (edges: [Int], isWhole: Bool) {
        var edges: [Int] = [], place = 0, pair = 0, isBlack = false
        while place < width {
            guard let run = run(isBlack: isBlack), place + run <= width else { return (edges, false) }
            place += run
            edges.append(place)
            if isBlack {
                if place == pair { edges.removeLast(2) }
                pair = place
            }
            isBlack.toggle()
        }
        return (edges, true)
    }

    private mutating func comparedRow(_ above: [Int]) -> (edges: [Int], isWhole: Bool) {
        var edges: [Int] = [], place = 0, isBlack = false, index = 0
        while place < width {
            guard let (mode, offset) = mode() else { return (edges, false) }
            index = max(0, index - 2)
            if index & 1 != (isBlack ? 1 : 0) { index = index > 0 ? index - 1 : index + 1 }
            while index < above.count, above[index] < place || above[index] == place && place > 0 || above[index] == 0 && !edges.isEmpty { index += 2 }
            let edge = index < above.count ? above[index] : width
            switch mode {
            case .pass: place = index + 1 < above.count ? above[index + 1] : width
            case .horizontal:
                for _ in 0 ..< 2 {
                    guard let run = run(isBlack: isBlack) else { return (edges, false) }
                    place = min(width, place + run)
                    guard append(place, to: &edges) else { return (edges, false) }
                    isBlack.toggle()
                }
            case .vertical:
                guard edge + offset >= place else { return (edges, false) }
                place = min(width, edge + offset)
                guard append(place, to: &edges) else { return (edges, false) }
                isBlack.toggle()
            }
        }
        return (edges, true)
    }

    public mutating func skipEnd() {
        end = last
        for _ in 0 ..< 2 where position + 12 <= end && peek(12) == 1 { position += 12 }
    }

    public mutating func rows(_ count: Int, _ layout: Layout, alignment: Int = 1, isCancelled: () -> Bool) -> [UInt8] {
        let rowBytes = (width + 7) / 8, start = position
        var output = [UInt8](repeating: 0, count: rowBytes * count), above: [Int] = []
        for row in 0 ..< count {
            if row & 63 == 0, isCancelled() { return [] }
            end = last
            var isPlain = layout != .compared
            if case let .lines(isCompared) = layout {
                guard skipLineEnds(isCancelled: isCancelled) else { return Array(output.prefix(row * rowBytes)) }
                if isCompared {
                    isPlain = peek(1) == 1
                    position += 1
                }
            }
            end = min(last, position + width * 32 + 4096)
            let (edges, isWhole) = isPlain ? plainRow() : comparedRow(above)
            if alignment > 1 {
                guard position <= end else { return Array(output.prefix(row * rowBytes)) }
                position += (start - position) & (alignment - 1)
            }
            for index in stride(from: 0, to: edges.count, by: 2) {
                for x in edges[index] ..< max(edges[index], index + 1 < edges.count ? edges[index + 1] : isWhole ? width : edges[index]) { output[row * rowBytes + x / 8] |= 128 >> UInt8(x & 7) }
            }
            guard isWhole || hasLineEnds else { return Array(output.prefix((row + 1) * rowBytes)) }
            above = edges
        }
        return output
    }
}

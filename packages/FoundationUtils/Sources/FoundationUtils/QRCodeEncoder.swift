import Foundation

public struct QRCodeEncoder: Equatable, Sendable {
    public enum Correction: String, CaseIterable, Sendable {
        case low = "L", medium = "M", quartile = "Q", high = "H"

        fileprivate var formatBits: Int {
            switch self {
            case .low: return 1
            case .medium: return 0
            case .quartile: return 3
            case .high: return 2
            }
        }

        fileprivate var checkLengths: [Int] {
            switch self {
            case .low: return [7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28, 28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30]
            case .medium: return [10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28]
            case .quartile: return [13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26, 30, 28, 30, 30, 30, 30, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30]
            case .high: return [17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26, 28, 30, 24, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30]
            }
        }

        fileprivate var blockCounts: [Int] {
            switch self {
            case .low: return [1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8, 8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25]
            case .medium: return [1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49]
            case .quartile: return [1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21, 20, 23, 23, 25, 27, 29, 34, 34, 35, 38, 40, 43, 45, 48, 51, 53, 56, 59, 62, 65, 68]
            case .high: return [1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25, 25, 25, 34, 30, 32, 35, 37, 40, 42, 45, 48, 51, 54, 57, 60, 63, 66, 70, 74, 77, 81]
            }
        }
    }

    public let size: Int
    private let modules: [Bool]

    public init?(_ text: String, correction: Correction) {
        guard let data = text.data(using: .isoLatin1, allowLossyConversion: false) else { return nil }
        self.init([UInt8](data), correction: correction)
    }

    public init?(_ bytes: [UInt8], correction: Correction) {
        guard !bytes.isEmpty, bytes.count <= 7089, let (version, segments) = Self.fit(bytes, correction) else { return nil }
        let codewords = Self.interleave(Self.pack(segments, version: version, correction: correction), version: version, correction: correction)
        var canvas = QRCodeCanvas(version: version)
        canvas.place(codewords)
        let best = (0 ..< 8).map { canvas.masked($0, formatBits: correction.formatBits) }.enumerated()
            .min { ($0.element.penalty, $0.offset) < ($1.element.penalty, $1.offset) }
        guard let best else { return nil }
        size = canvas.size
        modules = best.element.dark
    }

    public subscript(x: Int, y: Int) -> Bool {
        x >= 0 && y >= 0 && x < size && y < size && modules[y * size + x]
    }

    private static func fit(_ bytes: [UInt8], _ correction: Correction) -> (Int, [QRCodeSegment])? {
        for versions in [1 ... 9, 10 ... 26, 27 ... 40] {
            let segments = QRCodeSegment.cheapestSplit(bytes, version: versions.lowerBound)
            let length = segments.reduce(0) { $0 + $1.bitCount(versions.lowerBound) }
            if let version = versions.first(where: { length <= dataLength($0, correction) * 8 }) { return (version, segments) }
        }
        return nil
    }

    private static func dataLength(_ version: Int, _ correction: Correction) -> Int {
        QRCodeCanvas.codewordCount(version) - correction.checkLengths[version - 1] * correction.blockCounts[version - 1]
    }

    private static func pack(_ segments: [QRCodeSegment], version: Int, correction: Correction) -> [UInt8] {
        var bits: [Bool] = []
        func append(_ value: Int, _ count: Int) {
            for shift in (0 ..< count).reversed() { bits.append(value >> shift & 1 == 1) }
        }
        for segment in segments {
            append(segment.mode.rawValue, 4)
            append(segment.bytes.count, segment.mode.countBits(version))
            for (value, count) in segment.groups { append(value, count) }
        }
        let capacity = dataLength(version, correction)
        append(0, min(4, capacity * 8 - bits.count))
        append(0, (8 - bits.count % 8) % 8)
        var packed = stride(from: 0, to: bits.count, by: 8).map { start in
            bits[start ..< start + 8].reduce(UInt8(0)) { $0 << 1 | ($1 ? 1 : 0) }
        }
        var padding: UInt8 = 0xEC
        while packed.count < capacity {
            packed.append(padding)
            padding ^= 0xEC ^ 0x11
        }
        return packed
    }

    private static func interleave(_ data: [UInt8], version: Int, correction: Correction) -> [UInt8] {
        let blockCount = correction.blockCounts[version - 1], checkLength = correction.checkLengths[version - 1]
        let shortLength = data.count / blockCount, shortCount = blockCount - data.count % blockCount
        let divisor = QRCodeField.divisor(checkLength)
        var start = 0
        let blocks: [[UInt8]] = (0 ..< blockCount).map { index in
            let end = start + shortLength + (index < shortCount ? 0 : 1)
            defer { start = end }
            return Array(data[start ..< end])
        }
        let checks = blocks.map { QRCodeField.remainder($0, divisor) }
        var result: [UInt8] = []
        for index in 0 ... shortLength {
            for block in blocks where index < block.count { result.append(block[index]) }
        }
        for index in 0 ..< checkLength {
            for check in checks { result.append(check[index]) }
        }
        return result
    }
}

private struct QRCodeSegment {
    enum Mode: Int, CaseIterable {
        case numeric = 1, alphanumeric = 2, byte = 4

        func countBits(_ version: Int) -> Int {
            let step = version < 10 ? 0 : version < 27 ? 1 : 2
            switch self {
            case .numeric: return 10 + step * 2
            case .alphanumeric: return 9 + step * 2
            case .byte: return step == 0 ? 8 : 16
            }
        }

        var sixthsOfBitPerByte: Int {
            switch self {
            case .numeric: return 20
            case .alphanumeric: return 33
            case .byte: return 48
            }
        }

        func value(_ byte: UInt8) -> Int? {
            switch self {
            case .numeric: return (48 ... 57).contains(byte) ? Int(byte) - 48 : nil
            case .alphanumeric: return Self.alphabet.firstIndex(of: byte)
            case .byte: return Int(byte)
            }
        }

        private static let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:".utf8)
    }

    let mode: Mode
    var bytes: [UInt8]

    func bitCount(_ version: Int) -> Int {
        4 + mode.countBits(version) + groups.reduce(0) { $0 + $1.1 }
    }

    var groups: [(Int, Int)] {
        let values = bytes.compactMap(mode.value)
        let width = mode == .numeric ? 3 : mode == .alphanumeric ? 2 : 1
        return stride(from: 0, to: values.count, by: width).map { start in
            let group = values[start ..< min(start + width, values.count)]
            switch mode {
            case .numeric: return (group.reduce(0) { $0 * 10 + $1 }, group.count * 3 + 1)
            case .alphanumeric: return (group.reduce(0) { $0 * 45 + $1 }, group.count * 5 + 1)
            case .byte: return (group.reduce(0, +), 8)
            }
        }
    }

    static func cheapestSplit(_ bytes: [UInt8], version: Int) -> [QRCodeSegment] {
        let modes = Mode.allCases, unreachable = Int.max / 2
        let headers = modes.map { (4 + $0.countBits(version)) * 6 }
        var costs = headers
        var previous: [[Int]] = []
        for byte in bytes {
            let ends = modes.indices.map { modes[$0].value(byte) == nil ? unreachable : costs[$0] + modes[$0].sixthsOfBitPerByte }
            var next = ends, from = Array(modes.indices)
            for target in modes.indices {
                for source in modes.indices where ends[source] < unreachable {
                    let cost = (ends[source] + 5) / 6 * 6 + headers[target]
                    if cost < next[target] {
                        next[target] = cost
                        from[target] = source
                    }
                }
            }
            costs = next
            previous.append(from)
        }
        var mode = modes.indices.min { costs[$0] < costs[$1] } ?? 2
        var chosen: [Int] = []
        for from in previous.reversed() {
            mode = from[mode]
            chosen.append(mode)
        }
        return zip(bytes, chosen.reversed()).reduce(into: []) { result, item in
            if result.last?.mode == modes[item.1] {
                result[result.count - 1].bytes.append(item.0)
            } else {
                result.append(QRCodeSegment(mode: modes[item.1], bytes: [item.0]))
            }
        }
    }
}

private enum QRCodeField {
    static func multiply(_ a: UInt8, _ b: UInt8) -> UInt8 {
        var product = 0
        for shift in (0 ..< 8).reversed() {
            product = product << 1 ^ (product >> 7) * 0x11D
            if b >> shift & 1 == 1 { product ^= Int(a) }
        }
        return UInt8(product)
    }

    static func divisor(_ degree: Int) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: degree)
        result[degree - 1] = 1
        var root: UInt8 = 1
        for _ in 0 ..< degree {
            for index in 0 ..< degree {
                result[index] = multiply(result[index], root) ^ (index + 1 < degree ? result[index + 1] : 0)
            }
            root = multiply(root, 2)
        }
        return result
    }

    static func remainder(_ data: [UInt8], _ divisor: [UInt8]) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: divisor.count)
        for byte in data {
            let factor = byte ^ result.removeFirst()
            result.append(0)
            for index in divisor.indices { result[index] ^= multiply(divisor[index], factor) }
        }
        return result
    }
}

private struct QRCodeCanvas {
    let size: Int
    private let version: Int
    private var dark: [Bool]
    private var reserved: [Bool]

    static func codewordCount(_ version: Int) -> Int {
        var count = (16 * version + 128) * version + 64
        if version >= 2 {
            let alignments = version / 7 + 2
            count -= (25 * alignments - 10) * alignments - 55
            if version >= 7 { count -= 36 }
        }
        return count / 8
    }

    init(version: Int) {
        self.version = version
        size = version * 4 + 17
        dark = [Bool](repeating: false, count: size * size)
        reserved = dark
        for index in 0 ..< size {
            reserve(6, index, index % 2 == 0)
            reserve(index, 6, index % 2 == 0)
        }
        for (x, y) in [(3, 3), (size - 4, 3), (3, size - 4)] { drawRings(x, y, radius: 4) }
        let centers = alignmentCenters, last = centers.count - 1
        for (row, y) in centers.enumerated() {
            for (column, x) in centers.enumerated() where ![[0, 0], [0, last], [last, 0]].contains([row, column]) {
                drawRings(x, y, radius: 2)
            }
        }
        drawFormat(0)
        drawVersion()
    }

    private var alignmentCenters: [Int] {
        guard version > 1 else { return [] }
        let count = version / 7 + 2
        let step = version == 32 ? 26 : (version * 4 + count * 2 + 1) / (count * 2 - 2) * 2
        return [6] + (0 ..< count - 1).reversed().map { size - 7 - $0 * step }
    }

    private mutating func reserve(_ x: Int, _ y: Int, _ value: Bool) {
        dark[y * size + x] = value
        reserved[y * size + x] = true
    }

    private mutating func drawRings(_ centerX: Int, _ centerY: Int, radius: Int) {
        for y in centerY - radius ... centerY + radius where y >= 0 && y < size {
            for x in centerX - radius ... centerX + radius where x >= 0 && x < size {
                let ring = max(abs(x - centerX), abs(y - centerY))
                reserve(x, y, radius == 4 ? ring != 2 && ring != 4 : ring != 1)
            }
        }
    }

    private mutating func drawFormat(_ data: Int) {
        var check = data
        for _ in 0 ..< 10 { check = check << 1 ^ (check >> 9) * 0x537 }
        let bits = (data << 10 | check) ^ 0x5412
        for index in 0 ..< 15 {
            let value = bits >> index & 1 == 1
            let near = index < 6 ? index : index < 8 ? index + 1 : 14 - index
            if index < 8 {
                reserve(8, near, value)
                reserve(size - 1 - index, 8, value)
            } else {
                reserve(index == 8 ? 7 : near, 8, value)
                reserve(8, size - 15 + index, value)
            }
        }
        reserve(8, size - 8, true)
    }

    private mutating func drawVersion() {
        guard version >= 7 else { return }
        var check = version
        for _ in 0 ..< 12 { check = check << 1 ^ (check >> 11) * 0x1F25 }
        let bits = version << 12 | check
        for index in 0 ..< 18 {
            let value = bits >> index & 1 == 1
            reserve(size - 11 + index % 3, index / 3, value)
            reserve(index / 3, size - 11 + index % 3, value)
        }
    }

    mutating func place(_ codewords: [UInt8]) {
        var index = 0, upward = true
        var right = size - 1
        while right >= 1 {
            if right == 6 { right = 5 }
            for step in 0 ..< size {
                let y = upward ? size - 1 - step : step
                for x in [right, right - 1] where !reserved[y * size + x] && index < codewords.count * 8 {
                    dark[y * size + x] = codewords[index / 8] >> (7 - index % 8) & 1 == 1
                    index += 1
                }
            }
            upward.toggle()
            right -= 2
        }
    }

    func masked(_ mask: Int, formatBits: Int) -> (dark: [Bool], penalty: Int) {
        var copy = self
        for y in 0 ..< size {
            for x in 0 ..< size where !reserved[y * size + x] && Self.inverts(mask, x, y) { copy.dark[y * size + x].toggle() }
        }
        copy.drawFormat(formatBits << 3 | mask)
        return (copy.dark, copy.penalty)
    }

    private static func inverts(_ mask: Int, _ x: Int, _ y: Int) -> Bool {
        switch mask {
        case 0: return (x + y) % 2 == 0
        case 1: return y % 2 == 0
        case 2: return x % 3 == 0
        case 3: return (x + y) % 3 == 0
        case 4: return (x / 3 + y / 2) % 2 == 0
        case 5: return x * y % 2 + x * y % 3 == 0
        case 6: return (x * y % 2 + x * y % 3) % 2 == 0
        default: return ((x + y) % 2 + x * y % 3) % 2 == 0
        }
    }

    private var penalty: Int {
        var total = 0
        for line in 0 ..< size {
            total += linePenalty { dark[line * size + $0] } + linePenalty { dark[$0 * size + line] }
        }
        for y in 0 ..< size - 1 {
            for x in 0 ..< size - 1 {
                let value = dark[y * size + x]
                if value == dark[y * size + x + 1], value == dark[(y + 1) * size + x], value == dark[(y + 1) * size + x + 1] { total += 3 }
            }
        }
        let count = dark.lazy.filter { $0 }.count
        return total + abs(count * 20 - dark.count * 10) / dark.count * 10
    }

    private func linePenalty(_ value: (Int) -> Bool) -> Int {
        var total = 0, run = 0, window = 0
        for index in 0 ..< size {
            run = index > 0 && value(index) == value(index - 1) ? run + 1 : 1
            if run == 5 { total += 3 } else if run > 5 { total += 1 }
            window = (window << 1 | (value(index) ? 1 : 0)) & 0x7FF
            if index >= 10, window == 0x5D0 || window == 0x05D { total += 40 }
        }
        return total
    }
}

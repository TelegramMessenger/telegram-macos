import Foundation
@_spi(QRCode) import PlatformServices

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
        let lines = QRCodeLines(canvas)
        let masks = (0 ..< 8).map { lines.masked($0, format: canvas.formatModules(correction.formatBits << 3 | $0)) }
        let penalties = masks.map(\.penalty)
        guard let lowest = penalties.min(), let best = penalties.firstIndex(of: lowest) else { return nil }
        size = canvas.size
        modules = masks[best].modules
    }

    public subscript(x: Int, y: Int) -> Bool {
        x >= 0 && y >= 0 && x < size && y < size && modules[y * size + x]
    }

    private static func fit(_ bytes: [UInt8], _ correction: Correction) -> (QRCodeVersion, [QRCodeSegment])? {
        for versions in [1 ... 9, 10 ... 26, 27 ... 40] {
            let segments = QRCodeSegment.cheapestSplit(bytes, version: versions.lowerBound)
            let length = segments.reduce(0) { $0 + $1.bitCount(versions.lowerBound) }
            for number in versions {
                if let version = QRCodeVersion(number), length <= dataLength(version, correction) * 8 { return (version, segments) }
            }
        }
        return nil
    }

    private static func dataLength(_ version: QRCodeVersion, _ correction: Correction) -> Int {
        let blocks = version.blocks(correction.formatBits)
        return QRCodeCanvas.codewordCount(version.number) - blocks.checkLength * blocks.count
    }

    private static func pack(_ segments: [QRCodeSegment], version: QRCodeVersion, correction: Correction) -> [UInt8] {
        let capacity = dataLength(version, correction)
        var packed: [UInt8] = [], pending = 0, pendingCount = 0
        packed.reserveCapacity(capacity)
        func append(_ value: Int, _ count: Int) {
            pending = pending << count | value
            pendingCount += count
            while pendingCount >= 8 {
                pendingCount -= 8
                packed.append(UInt8(truncatingIfNeeded: pending >> pendingCount))
            }
            pending &= 0xFF
        }
        for segment in segments {
            append(segment.mode.rawValue, 4)
            append(segment.bytes.count, segment.mode.countBits(version.number))
            segment.forEachGroup(append)
        }
        append(0, min(4, capacity * 8 - packed.count * 8 - pendingCount))
        append(0, (8 - pendingCount) % 8)
        var padding: UInt8 = 0xEC
        while packed.count < capacity {
            packed.append(padding)
            padding ^= 0xEC ^ 0x11
        }
        return packed
    }

    private static func interleave(_ data: [UInt8], version: QRCodeVersion, correction: Correction) -> [UInt8] {
        let (blockCount, checkLength) = version.blocks(correction.formatBits)
        let shortLength = data.count / blockCount, shortCount = blockCount - data.count % blockCount
        let divisor = QRCodeCorrection.divisor(checkLength)
        var start = 0
        let blocks: [[UInt8]] = (0 ..< blockCount).map { index in
            let end = start + shortLength + (index < shortCount ? 0 : 1)
            defer { start = end }
            return Array(data[start ..< end])
        }
        let checks = blocks.map { QRCodeCorrection.remainder($0, divisor) }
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
            case .alphanumeric:
                let value = Self.alphanumericValues[Int(byte)]
                return value < 0 ? nil : Int(value)
            case .byte: return Int(byte)
            }
        }

        private static let alphanumericValues: [Int8] = {
            var values = [Int8](repeating: -1, count: 256)
            for (value, byte) in "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:".utf8.enumerated() { values[Int(byte)] = Int8(value) }
            return values
        }()
    }

    let mode: Mode
    var bytes: [UInt8]

    func bitCount(_ version: Int) -> Int {
        var count = 4 + mode.countBits(version)
        forEachGroup { count += $1 }
        return count
    }

    func forEachGroup(_ body: (Int, Int) -> Void) {
        let (width, base, header, bits) = mode == .numeric ? (3, 10, 1, 3) : mode == .alphanumeric ? (2, 45, 1, 5) : (1, 1, 0, 8)
        for start in stride(from: 0, to: bytes.count, by: width) {
            let end = min(start + width, bytes.count)
            var group = 0
            for index in start ..< end { group = group * base + (mode.value(bytes[index]) ?? 0) }
            body(group, (end - start) * bits + header)
        }
    }

    static func cheapestSplit(_ bytes: [UInt8], version: Int) -> [QRCodeSegment] {
        let modes = Mode.allCases, unreachable = Int.max / 2
        let headers = modes.map { (4 + $0.countBits(version)) * 6 }
        var costs = headers, ends = headers
        var previous = [UInt8](repeating: 0, count: bytes.count * modes.count)
        for (position, byte) in bytes.enumerated() {
            for index in 0 ..< modes.count {
                ends[index] = modes[index].value(byte) == nil ? unreachable : costs[index] + modes[index].sixthsOfBitPerByte
            }
            for target in 0 ..< modes.count {
                var cost = ends[target], from = target
                for source in 0 ..< modes.count where ends[source] < unreachable {
                    let other = (ends[source] + 5) / 6 * 6 + headers[target]
                    if other < cost { (cost, from) = (other, source) }
                }
                costs[target] = cost
                previous[position * modes.count + target] = UInt8(from)
            }
        }
        var mode = modes.indices.min { costs[$0] < costs[$1] } ?? 2
        var segments: [QRCodeSegment] = [], end = bytes.count
        for position in (0 ... bytes.count).reversed() {
            let from = position == 0 ? -1 : Int(previous[(position - 1) * modes.count + mode])
            guard position == 0 || position < bytes.count else {
                mode = from
                continue
            }
            if from != mode {
                segments.append(QRCodeSegment(mode: modes[mode], bytes: Array(bytes[position ..< end])))
                end = position
                mode = from
            }
        }
        return segments.reversed()
    }
}

private struct QRCodeCanvas {
    let size: Int
    private let version: Int
    private(set) var dark: [Bool]
    private(set) var reserved: [Bool]

    static func codewordCount(_ version: Int) -> Int {
        var count = (16 * version + 128) * version + 64
        if version >= 2 {
            let alignments = version / 7 + 2
            count -= (25 * alignments - 10) * alignments - 55
            if version >= 7 { count -= 36 }
        }
        return count / 8
    }

    init(version: QRCodeVersion) {
        self.version = version.number
        size = version.size
        dark = [Bool](repeating: false, count: size * size)
        reserved = dark
        for index in 0 ..< size {
            reserve(6, index, index % 2 == 0)
            reserve(index, 6, index % 2 == 0)
        }
        for (x, y) in [(3, 3), (size - 4, 3), (3, size - 4)] { drawRings(x, y, radius: 4) }
        let centers = version.centers, last = centers.count - 1
        for (row, y) in centers.enumerated() {
            for (column, x) in centers.enumerated() where ![[0, 0], [0, last], [last, 0]].contains([row, column]) {
                drawRings(x, y, radius: 2)
            }
        }
        for (x, y, value) in formatModules(0) { reserve(x, y, value) }
        drawVersion()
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

    func formatModules(_ data: Int) -> [(x: Int, y: Int, value: Bool)] {
        let bits = QRCodeVersion.formats[data]
        return (0 ..< 15).flatMap { index -> [(x: Int, y: Int, value: Bool)] in
            let value = bits >> index & 1 == 1
            let near = index < 6 ? index : index < 8 ? index + 1 : 14 - index
            return index < 8 ? [(8, near, value), (size - 1 - index, 8, value)] : [(index == 8 ? 7 : near, 8, value), (8, size - 15 + index, value)]
        } + [(8, size - 8, true)]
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
        let count = codewords.count * 8
        var index = 0, upward = true
        var right = size - 1
        while right >= 1 {
            if right == 6 { right = 5 }
            for step in 0 ..< size {
                let y = upward ? size - 1 - step : step
                for module in [y * size + right, y * size + right - 1] where !reserved[module] && index < count {
                    dark[module] = codewords[index / 8] >> (7 - index % 8) & 1 == 1
                    index += 1
                }
            }
            upward.toggle()
            right -= 2
        }
    }
}

private struct QRCodeLines {
    private static let maskPeriod = 12
    private static let maskPatterns: [UInt64] = (0 ..< 8).flatMap { mask in
        (0 ..< maskPeriod * 2).map { line in
            (0 ..< maskPeriod).reduce(0) { pattern, place in
                let inverted = line < maskPeriod ? QRCodeVersion.isMasked(place, line, mask) : QRCodeVersion.isMasked(line - maskPeriod, place, mask)
                return inverted ? pattern | 0x1001_0010_0100_1001 << UInt64(place) : pattern
            }
        }
    }

    private let size: Int
    private let stride: Int
    private var words: [UInt64]
    private let free: [UInt64]

    init(_ canvas: QRCodeCanvas) {
        let size = canvas.size, stride = size / 64 + 2, dark = canvas.dark, reserved = canvas.reserved
        func lines(_ value: (Int) -> Bool) -> [UInt64] {
            var words: [UInt64] = []
            words.reserveCapacity(size * 2 * stride)
            for (across, along) in [(size, 1), (1, size)] {
                for line in 0 ..< size {
                    for start in Swift.stride(from: 0, to: stride * 64, by: 64) {
                        var word: UInt64 = 0
                        for place in start ..< max(start, min(start + 64, size)) where value(line * across + place * along) {
                            word |= 1 << UInt64(place - start)
                        }
                        words.append(word)
                    }
                }
            }
            return words
        }
        let words = lines { dark[$0] }, free = lines { !reserved[$0] }
        (self.size, self.stride, self.words, self.free) = (size, stride, words, free)
    }

    var modules: [Bool] {
        (0 ..< size).flatMap { y in
            (0 ..< size).map { x in
                let word = words[y * stride + x / 64]
                return word >> UInt64(x % 64) & 1 == 1
            }
        }
    }

    func masked(_ mask: Int, format: [(x: Int, y: Int, value: Bool)]) -> QRCodeLines {
        var copy = self
        for line in 0 ..< size * 2 {
            let place = line < size ? line % Self.maskPeriod : Self.maskPeriod + (line - size) % Self.maskPeriod
            let pattern = Self.maskPatterns[mask * Self.maskPeriod * 2 + place]
            for word in 0 ..< stride - 1 {
                let turned = word % 3 == 0 ? pattern : word % 3 == 1 ? pattern >> 4 | pattern << 56 : pattern >> 8 | pattern << 52
                copy.words[line * stride + word] ^= turned & free[line * stride + word]
            }
        }
        for (x, y, value) in format {
            copy.set(y * stride + x / 64, x % 64, value)
            copy.set((size + x) * stride + y / 64, y % 64, value)
        }
        return copy
    }

    private mutating func set(_ word: Int, _ bit: Int, _ value: Bool) {
        words[word] = words[word] & ~(1 << UInt64(bit)) | (value ? 1 : 0) << UInt64(bit)
    }

    var penalty: Int {
        var runs = 0, finders = 0, blocks = 0, dark = 0
        for word in 0 ..< stride - 1 {
            func starts(_ span: Int) -> UInt64 {
                let count = size - span + 1 - word * 64
                return count >= 64 ? .max : count <= 0 ? 0 : 1 << UInt64(count) - 1
            }
            let pairs = starts(2), fives = starts(5), sixes = starts(6), elevens = starts(11)
            for line in 0 ..< size * 2 {
                let place = line * stride + word, low = words[place], high = words[place + 1]
                func next(_ count: UInt64) -> UInt64 { low &>> count | high &<< (64 &- count) }
                let b1 = next(1), b2 = next(2), b3 = next(3), b4 = next(4), b5 = next(5), b6 = next(6)
                let b7 = next(7), b8 = next(8), b9 = next(9), b10 = next(10)
                let inner = (b1 ^ b2) | (b2 ^ b3) | (b3 ^ b4)
                let run = ~(inner | (low ^ b1)) & fives
                runs += run.nonzeroBitCount + 2 * (run & ~(~(inner | (b4 ^ b5)) & sixes)).nonzeroBitCount
                let before = low & ~b1 & b2 & b3 & b4 & ~b5 & b6 & ~(b7 | b8 | b9 | b10)
                let after = ~(low | b1 | b2 | b3) & b4 & ~b5 & b6 & b7 & b8 & ~b9 & b10
                finders += ((before | after) & elevens).nonzeroBitCount
                guard line < size else { continue }
                dark += low.nonzeroBitCount
                guard line + 1 < size else { continue }
                let below = words[place + stride], beside = below >> 1 | words[place + stride + 1] << 63
                blocks += (~((low ^ b1) | (low ^ below) | (b1 ^ beside)) & pairs).nonzeroBitCount
            }
        }
        let count = size * size
        return runs + finders * 40 + blocks * 3 + abs(dark * 20 - count * 10) / count * 10
    }
}

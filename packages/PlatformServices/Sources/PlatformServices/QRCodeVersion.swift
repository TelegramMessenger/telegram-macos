@_spi(QRCode) public struct QRCodeVersion {
    private static let checkLengths = [
        [10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28],
        [7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28, 28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
        [17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26, 28, 30, 24, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
        [13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26, 30, 28, 30, 30, 30, 30, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
    ]
    private static let blockCounts = [
        [1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49],
        [1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8, 8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25],
        [1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25, 25, 25, 34, 30, 32, 35, 37, 40, 42, 45, 48, 51, 54, 57, 60, 63, 66, 70, 74, 77, 81],
        [1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21, 20, 23, 23, 25, 27, 29, 34, 34, 35, 38, 40, 43, 45, 48, 51, 53, 56, 59, 62, 65, 68],
    ]
    public static let formats = (0 ..< 32).map { format in
        (0 ..< 5).reversed().reduce(format << 10) { $0 >> ($1 + 10) & 1 == 1 ? $0 ^ 0x537 << $1 : $0 } ^ format << 10 ^ 0x5412
    }
    private static let maximumDistance = 3

    public let number: Int
    public let size: Int
    public let centers: [Int]

    public init?(_ number: Int) {
        guard (1 ... 40).contains(number) else { return nil }
        let size = number * 4 + 17, count = number == 1 ? 0 : number / 7 + 2
        let step = (number * 8 + count * 3 + 5) / max(1, count * 4 - 4) * 2
        (self.number, self.size) = (number, size)
        centers = (0 ..< count).map { $0 == 0 ? 6 : size - 7 - (count - 1 - $0) * step }
    }

    public func blocks(_ level: Int) -> (count: Int, checkLength: Int) { (Self.blockCounts[level][number - 1], Self.checkLengths[level][number - 1]) }

    func isCorner(_ x: Int, _ y: Int) -> Bool { x < 9 && y < 9 || x < 9 && y >= size - 9 || x >= size - 9 && y < 9 }

    func message(in modules: [Bool]) -> QRCodeMessage? {
        let first = (0 ..< 15).map { $0 < 8 ? (8, $0 < 6 ? $0 : $0 + 1) : ($0 == 8 ? 7 : 14 - $0, 8) }
        let second = (0 ..< 15).map { $0 < 8 ? (size - 1 - $0, 8) : (8, size - 15 + $0) }
        let copies = [first, second].map { places in
            places.enumerated().reduce(0) { $0 | (modules[$1.element.1 * size + $1.element.0] ? 1 << $1.offset : 0) }
        }
        let formats = Self.formats.enumerated().map { format in (format.offset, copies.map { (format.element ^ $0).nonzeroBitCount }.min() ?? 15) }
        for (format, distance) in formats.sorted(by: { $0.1 < $1.1 }).prefix(2) where distance <= Self.maximumDistance {
            if let data = data(in: modules, level: format >> 3, mask: format & 7), let message = QRCodeMessage(data, version: number) { return message }
        }
        return nil
    }

    private func data(in modules: [Bool], level: Int, mask: Int) -> [UInt8]? {
        let codewords = self.codewords(in: modules, mask: mask)
        let (count, checkLength) = blocks(level)
        let shared = (codewords.count / count - checkLength) * count, long = codewords.count % count
        var blocks = [[UInt8]](repeating: [], count: count)
        for (index, codeword) in codewords.enumerated() {
            let block = index < shared ? index % count : index < shared + long ? count - long + index - shared : (index - shared - long) % count
            blocks[block].append(codeword)
        }
        var result: [UInt8] = []
        for block in blocks {
            let maximumErrors = checkLength / 2 - (checkLength <= 10 ? 1 : 0)
            guard let block = QRCodeCorrection.corrected(block, checkLength: checkLength, maximumErrors: maximumErrors) else { return nil }
            result += block.dropLast(checkLength)
        }
        return result
    }

    private func codewords(in modules: [Bool], mask: Int) -> [UInt8] {
        let near = (0 ..< size).map { place in centers.contains { abs($0 - place) <= 2 } }
        var result: [UInt8] = [], codeword = 0, count = 0
        for pair in stride(from: size - 1, to: 0, by: -2) {
            let right = pair > 6 ? pair : pair - 1
            for step in 0 ..< size {
                let y = (right + 1) & 2 == 0 ? size - 1 - step : step
                for x in [right, right - 1] where !isFixed(x, y, near) {
                    codeword = codeword << 1 | (modules[y * size + x] != Self.isMasked(x, y, mask) ? 1 : 0)
                    count += 1
                    if count & 7 == 0 {
                        result.append(UInt8(codeword))
                        codeword = 0
                    }
                }
            }
        }
        return result
    }

    private func isFixed(_ x: Int, _ y: Int, _ near: [Bool]) -> Bool {
        if x == 6 || y == 6 || x < 9 && y < 9 || x < 9 && y >= size - 8 || x >= size - 8 && y < 9 { return true }
        if number >= 7, x < 6 && y >= size - 11 || y < 6 && x >= size - 11 { return true }
        return near[x] && near[y] && !isCorner(x, y)
    }

    public static func isMasked(_ x: Int, _ y: Int, _ mask: Int) -> Bool {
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
}

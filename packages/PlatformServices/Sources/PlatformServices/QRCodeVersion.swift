struct QRCodeVersion {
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
    private static let formats = (0 ..< 32).map { format in
        (0 ..< 5).reversed().reduce(format << 10) { $0 >> ($1 + 10) & 1 == 1 ? $0 ^ 0x537 << $1 : $0 } ^ format << 10 ^ 0x5412
    }
    private static let maximumDistance = 3

    let number: Int
    let size: Int
    let centers: [Int]

    init?(_ number: Int) {
        guard (1 ... 40).contains(number) else { return nil }
        let size = number * 4 + 17, count = number == 1 ? 0 : number / 7 + 2
        let step = (number * 8 + count * 3 + 5) / max(1, count * 4 - 4) * 2
        (self.number, self.size) = (number, size)
        var centers: [Int] = []
        centers.reserveCapacity(count)
        for i in 0..<count { centers.append(i == 0 ? 6 : size - 7 - (count - 1 - i) * step) }
        self.centers = centers
    }

    func blocks(_ level: Int) -> (count: Int, checkLength: Int) { (Self.blockCounts[level][number - 1], Self.checkLengths[level][number - 1]) }

    @inline(__always)
    func isCorner(_ x: Int, _ y: Int) -> Bool { x < 9 && y < 9 || x < 9 && y >= size - 9 || x >= size - 9 && y < 9 }

    func message(in modules: [Bool], transposed: Bool = false) -> QRCodeMessage? {
        var copy0 = 0, copy1 = 0
        for i in 0..<15 {
            let x0 = i < 8 ? 8 : (i == 8 ? 7 : 14 &- i)
            let y0 = i < 8 ? (i < 6 ? i : i &+ 1) : 8
            if modules[transposed ? x0 * size &+ y0 : y0 * size &+ x0] { copy0 |= 1 << i }
            let x1 = i < 8 ? size &- 1 &- i : 8
            let y1 = i < 8 ? 8 : size &- 15 &+ i
            if modules[transposed ? x1 * size &+ y1 : y1 * size &+ x1] { copy1 |= 1 << i }
        }
        var best0 = 0, dist0 = 16, best1 = 0, dist1 = 16
        for format in 0..<32 {
            let bits = Self.formats[format]
            let d = min((bits ^ copy0).nonzeroBitCount, (bits ^ copy1).nonzeroBitCount)
            if d < dist0 {
                best1 = best0; dist1 = dist0
                best0 = format; dist0 = d
            } else if d < dist1 {
                best1 = format; dist1 = d
            }
        }
        if dist0 <= Self.maximumDistance {
            if let data = data(in: modules, level: best0 >> 3, mask: best0 & 7, transposed: transposed), let message = QRCodeMessage(data, version: number) { return message }
        }
        if dist1 <= Self.maximumDistance {
            if let data = data(in: modules, level: best1 >> 3, mask: best1 & 7, transposed: transposed), let message = QRCodeMessage(data, version: number) { return message }
        }
        return nil
    }

    private func data(in modules: [Bool], level: Int, mask: Int, transposed: Bool) -> [UInt8]? {
        let codewords = self.codewords(in: modules, mask: mask, transposed: transposed)
        let (count, checkLength) = blocks(level)
        let shortLen = codewords.count / count
        let shortData = shortLen - checkLength
        let shared = shortData * count, long = codewords.count % count, firstLong = count - long
        var result: [UInt8] = []
        result.reserveCapacity(codewords.count - count * checkLength)
        let maximumErrors = checkLength / 2 - (checkLength <= 10 ? 1 : 0)
        var shortBlock = [UInt8](repeating: 0, count: shortLen)
        var longBlock = long > 0 ? [UInt8](repeating: 0, count: shortLen + 1) : []
        for b in 0..<count {
            let isLong = b >= firstLong
            if isLong {
                var k = 0, src = b
                while k < shortData { longBlock[k] = codewords[src]; src &+= count; k &+= 1 }
                longBlock[shortData] = codewords[shared &+ (b &- firstLong)]
                var c = 0
                src = shared &+ long &+ b
                while c < checkLength { longBlock[shortData &+ 1 &+ c] = codewords[src]; src &+= count; c &+= 1 }
                guard let corrected = QRCodeCorrection.corrected(longBlock, checkLength: checkLength, maximumErrors: maximumErrors) else { return nil }
                result.append(contentsOf: corrected.prefix(shortData &+ 1))
            } else {
                var k = 0, src = b
                while k < shortData { shortBlock[k] = codewords[src]; src &+= count; k &+= 1 }
                var c = 0
                src = shared &+ long &+ b
                while c < checkLength { shortBlock[shortData &+ c] = codewords[src]; src &+= count; c &+= 1 }
                guard let corrected = QRCodeCorrection.corrected(shortBlock, checkLength: checkLength, maximumErrors: maximumErrors) else { return nil }
                result.append(contentsOf: corrected.prefix(shortData))
            }
        }
        return result
    }

    private func codewords(in modules: [Bool], mask: Int, transposed: Bool) -> [UInt8] {
        var near = [Bool](repeating: false, count: size)
        for center in centers {
            let lo = max(0, center &- 2), hi = min(size &- 1, center &+ 2)
            for p in lo...hi { near[p] = true }
        }
        var result: [UInt8] = []
        result.reserveCapacity((size * size) >> 3)
        var codeword = 0, count = 0
        var pair = size &- 1
        while pair > 0 {
            let right = pair > 6 ? pair : pair &- 1
            let upward = ((right &+ 1) & 2) == 0
            for step in 0..<size {
                let y = upward ? size &- 1 &- step : step
                let x0 = right
                if !isFixed(x0, y, near) {
                    let bit = modules[transposed ? x0 * size &+ y : y * size &+ x0]
                    codeword = (codeword << 1) | (bit != Self.isMasked(x0, y, mask) ? 1 : 0)
                    count &+= 1
                    if (count & 7) == 0 { result.append(UInt8(truncatingIfNeeded: codeword)); codeword = 0 }
                }
                let x1 = right &- 1
                if !isFixed(x1, y, near) {
                    let bit = modules[transposed ? x1 * size &+ y : y * size &+ x1]
                    codeword = (codeword << 1) | (bit != Self.isMasked(x1, y, mask) ? 1 : 0)
                    count &+= 1
                    if (count & 7) == 0 { result.append(UInt8(truncatingIfNeeded: codeword)); codeword = 0 }
                }
            }
            pair &-= 2
        }
        return result
    }

    @inline(__always)
    private func isFixed(_ x: Int, _ y: Int, _ near: [Bool]) -> Bool {
        if x == 6 || y == 6 || (x < 9 && y < 9) || (x < 9 && y >= size &- 8) || (x >= size &- 8 && y < 9) { return true }
        if number >= 7 && ((x < 6 && y >= size &- 11) || (y < 6 && x >= size &- 11)) { return true }
        return near[x] && near[y] && !isCorner(x, y)
    }

    @inline(__always)
    private static func isMasked(_ x: Int, _ y: Int, _ mask: Int) -> Bool {
        switch mask {
        case 0: return ((x &+ y) & 1) == 0
        case 1: return (y & 1) == 0
        case 2: return x % 3 == 0
        case 3: return (x &+ y) % 3 == 0
        case 4: return ((x / 3 &+ (y >> 1)) & 1) == 0
        case 5: return ((x &* y) & 1) &+ (x &* y) % 3 == 0
        case 6: return ((((x &* y) & 1) &+ (x &* y) % 3) & 1) == 0
        default: return ((((x &+ y) & 1) &+ (x &* y) % 3) & 1) == 0
        }
    }
}

import Foundation

typealias QRCodePoint = SIMD2<Double>

struct QRCodePicture {
    private static let maximumPixels = 16 << 20
    private static let minimumSide = 21
    private static let minimumContrast: Int64 = 160, weightUnit: Int64 = 1 << 32

    let width: Int
    let scale: Double
    let gray: [UInt8], offsets: [Int]
    var height: Int { offsets.count }
    var columns: Int { (width + 7) >> 3 }
    private(set) var thresholds: [UInt8] = []

    private init(width: Int, height: Int, scale: Double, repeats: (Int) -> Bool, draw: (Int, Int, inout [UInt8]) -> Void) {
        var offsets = [Int](repeating: 0, count: height)
        for y in 1 ..< height { offsets[y] = offsets[y - 1] + (repeats(y) ? 0 : width) }
        var gray = [UInt8](repeating: 0, count: offsets[height - 1] + width)
        for y in 0 ..< height where y == 0 || offsets[y] != offsets[y - 1] { draw(y, offsets[y], &gray) }
        (self.width, self.scale, self.gray, self.offsets) = (width, scale, gray, offsets)
    }

    static func levels(of image: PlatformImage) -> [QRCodePicture] {
        let row = image.width.multipliedReportingOverflow(by: 4), size = row.partialValue.multipliedReportingOverflow(by: image.height)
        guard min(image.width, image.height) >= minimumSide, !row.overflow, !size.overflow,
              let pixels = image.pixels?.premultipliedRGBA, pixels.count == size.partialValue else { return [] }
        var step = 1
        while (image.width / step) * (image.height / step) > maximumPixels { step += 1 }
        let width = image.width / step, height = image.height / step, stride = step * row.partialValue
        guard min(width, height) >= minimumSide else { return [] }
        func block(_ y: Int) -> Data { pixels[pixels.startIndex + y * stride ..< pixels.startIndex + (y + 1) * stride] }
        var level = QRCodePicture(width: width, height: height, scale: Double(step), repeats: { block($0) == block($0 - 1) }) { y, offset, gray in
            var sums = [Int](repeating: 0, count: step > 1 ? width : 0)
            for part in 0 ..< step {
                let start = pixels.startIndex + y * stride + part * row.partialValue
                let line = [UInt8](pixels[start ..< start + width * step * 4])
                for x in 0 ..< width * step {
                    let color = Int(line[x * 4]) &* 77 &+ Int(line[x * 4 + 1]) &* 150 &+ Int(line[x * 4 + 2]) &* 29
                    let value = min(255, color >> 8 &+ 255 &- Int(line[x * 4 + 3]))
                    if step == 1 { gray[offset + x] = UInt8(truncatingIfNeeded: value) } else { sums[x / step] += value }
                }
            }
            for (x, sum) in sums.enumerated() { gray[offset + x] = UInt8(sum / (step * step)) }
        }
        var levels: [QRCodePicture] = []
        while true {
            let half = level.halved()
            level.thresholds = thresholds(half.gray, width: half.width, offsets: half.offsets)
            levels.append(level)
            if min(level.width, level.height) < 2 * minimumSide { return levels }
            level = half
        }
    }

    private func halved() -> QRCodePicture {
        let columns = (width + 1) / 2
        func bottomRow(_ y: Int) -> Int { offsets[min(y * 2 + 1, height - 1)] }
        return QRCodePicture(width: columns, height: (height + 1) / 2, scale: scale * 2, repeats: { bottomRow($0) == offsets[$0 * 2 - 2] }) { y, start, result in
            let top = offsets[y * 2], bottom = bottomRow(y)
            for x in 0 ..< columns {
                let left = x &* 2, right = min(left &+ 1, width &- 1)
                let sum = Int(gray[top &+ left]) &+ Int(gray[top &+ right]) &+ Int(gray[bottom &+ left]) &+ Int(gray[bottom &+ right])
                result[start + x] = UInt8(truncatingIfNeeded: (sum &+ 2) >> 2)
            }
        }
    }

    static func thresholds(_ gray: [UInt8], width: Int, offsets: [Int]? = nil) -> [UInt8] {
        let height = offsets?.count ?? gray.count / width, columns = (width + 3) >> 2, rows = (height + 3) >> 2
        var contrasts = [Int64](repeating: 0, count: columns * rows), copies: Int64 = 0
        func start(_ y: Int) -> Int { offsets?[y] ?? y * width }
        func edge(_ a: Int64, _ b: Int64) -> Int64 {
            let weight = abs(a &- b)
            return weight > 2 ? weight &* (weightUnit &+ a &+ b) : 0
        }
        for y in 0 ..< height {
            copies += 1
            let first = start(y), below = start(min(y + 1, height - 1)), row = (y >> 2) * columns
            if y & 3 != 3, y + 1 < height, first == below { continue }
            for x in 0 ..< width {
                let index = first &+ x, value = Int64(gray[index]), right = x &+ 1 < width ? index &+ 1 : index
                contrasts[row &+ (x >> 2)] &+= edge(value, Int64(gray[right])) &* copies &+ edge(value, Int64(gray[below &+ x]))
            }
            copies = 0
        }
        return spread(contrasts, width: columns).map {
            let weight = $0 / weightUnit, sum = $0 % weightUnit
            return weight < minimumContrast ? 0 : UInt8(clamping: (sum / weight + 1) / 2)
        }
    }

    static func spread(_ values: [Int64], width: Int, center: Int64 = 1) -> [Int64] {
        var result = values
        for (length, step) in [(width, 1), (values.count, width)] {
            let source = result
            for start in stride(from: 0, to: source.count, by: length) {
                for i in start ..< start + length {
                    result[i] = source[i < start + step ? i : i &- step] &+ center &* source[i] &+ source[i < start + length - step ? i &+ step : i]
                }
            }
        }
        return result
    }

    func difference(_ x: Int, _ y: Int) -> Int { Int(gray[offsets[y] + x]) - Int(thresholds[y >> 3 * columns + x >> 3]) }

    func difference(_ place: QRCodePoint) -> Double {
        let x = min(max(0, Int(place.x / scale)), width - 1), y = min(max(0, Int(place.y / scale)), height - 1)
        return value(place) - Double(thresholds[y >> 3 * columns + x >> 3])
    }

    func value(_ place: QRCodePoint) -> Double {
        let place = place / scale - 0.5
        let x = place.x > 0 ? min(place.x, Double(width - 1)) : 0, y = place.y > 0 ? min(place.y, Double(height - 1)) : 0
        let left = Int(x), top = Int(y), right = min(left + 1, width - 1), bottom = min(top + 1, height - 1), across = x - Double(left), along = y - Double(top)
        func sample(_ row: Int) -> Double { Double(gray[row + left]) * (1 - across) + Double(gray[row + right]) * across }
        return sample(offsets[top]) * (1 - along) + sample(offsets[bottom]) * along
    }
}

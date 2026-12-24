import Foundation

typealias QRCodePoint = SIMD2<Double>

struct QRCodePicture {
    private static let maximumPixels = 16 << 20
    private static let minimumSide = 21
    private static let minimumContrast = 160

    let width: Int
    let height: Int
    let scale: Double
    let gray: [UInt8]
    let columns: Int
    private(set) var thresholds: [UInt8] = []

    private init(width: Int, height: Int, scale: Double, gray: [UInt8]) {
        (self.width, self.height, self.scale, self.gray, columns) = (width, height, scale, gray, (width + 7) >> 3)
    }

    static func levels(of image: PlatformImage) -> [QRCodePicture] {
        guard let whole = whole(image) else { return [] }
        var levels = [whole]
        while let last = levels.last, min(last.width, last.height) >= 2 * minimumSide { levels.append(last.halved()) }
        let reduced = levels.dropFirst() + [levels[levels.count - 1].halved()]
        return zip(levels, reduced).map { level, half in
            var level = level
            level.thresholds = thresholds(half.gray, width: half.width)
            return level
        }
    }

    private static func whole(_ image: PlatformImage) -> QRCodePicture? {
        let row = image.width.multipliedReportingOverflow(by: 4), size = row.partialValue.multipliedReportingOverflow(by: image.height)
        guard min(image.width, image.height) >= minimumSide, !row.overflow, !size.overflow,
              let pixels = image.pixels?.premultipliedRGBA, pixels.count == size.partialValue else { return nil }
        var step = 1
        while (image.width / step) * (image.height / step) > maximumPixels { step += 1 }
        let width = image.width / step, height = image.height / step
        guard min(width, height) >= minimumSide else { return nil }
        var gray = [UInt8](repeating: 0, count: width * height)
        for y in 0 ..< height {
            var sums = [Int](repeating: 0, count: step > 1 ? width : 0)
            for part in 0 ..< step {
                let start = pixels.startIndex + (y * step + part) * row.partialValue
                let line = [UInt8](pixels[start ..< start + width * step * 4])
                for x in 0 ..< width * step {
                    let color = Int(line[x * 4]) &* 77 &+ Int(line[x * 4 + 1]) &* 150 &+ Int(line[x * 4 + 2]) &* 29
                    let value = min(255, color >> 8 &+ 255 &- Int(line[x * 4 + 3]))
                    if step == 1 { gray[y * width + x] = UInt8(truncatingIfNeeded: value) } else { sums[x / step] += value }
                }
            }
            for (x, sum) in sums.enumerated() { gray[y * width + x] = UInt8(sum / (step * step)) }
        }
        return QRCodePicture(width: width, height: height, scale: Double(step), gray: gray)
    }

    private func halved() -> QRCodePicture {
        let columns = (width + 1) / 2, rows = (height + 1) / 2
        var result = [UInt8](repeating: 0, count: columns * rows)
        for y in 0 ..< rows {
            let top = y * 2 * width, bottom = min(y * 2 + 1, height - 1) * width
            for x in 0 ..< columns {
                let left = x &* 2, right = min(left &+ 1, width &- 1)
                let sum = Int(gray[top &+ left]) &+ Int(gray[top &+ right]) &+ Int(gray[bottom &+ left]) &+ Int(gray[bottom &+ right])
                result[y * columns + x] = UInt8(truncatingIfNeeded: (sum &+ 2) >> 2)
            }
        }
        return QRCodePicture(width: columns, height: rows, scale: scale * 2, gray: result)
    }

    static func thresholds(_ gray: [UInt8], width: Int) -> [UInt8] {
        let height = gray.count / width, columns = (width + 3) >> 2, rows = (height + 3) >> 2
        var weights = [Int](repeating: 0, count: columns * rows), sums = weights
        for y in 0 ..< height {
            let start = y * width, below = y + 1 < height ? width : 0
            for column in 0 ..< columns {
                var weight = 0, sum = 0
                for index in start + column << 2 ..< start + min(width, (column + 1) << 2) {
                    let value = Int(gray[index]), next = Int(gray[index &+ 1 < start + width ? index &+ 1 : index]), down = Int(gray[index &+ below])
                    let across = abs(value &- next), along = abs(value &- down)
                    if across > 2 { (weight, sum) = (weight &+ across, sum &+ across &* (value &+ next)) }
                    if along > 2 { (weight, sum) = (weight &+ along, sum &+ along &* (value &+ down)) }
                }
                weights[y >> 2 * columns + column] += weight
                sums[y >> 2 * columns + column] += sum
            }
        }
        return zip(spread(weights, width: columns), spread(sums, width: columns)).map { $0 < minimumContrast ? 0 : UInt8(clamping: ($1 / $0 + 1) / 2) }
    }

    static func spread(_ values: [Int], width: Int, center: Int = 1) -> [Int] {
        var result = values
        for step in [1, width] {
            let source = result, last = (step == 1 ? width : values.count / width) - 1
            for index in source.indices {
                let place = step == 1 ? index % width : index / width
                result[index] = source[index] * center + source[place > 0 ? index - step : index] + source[place < last ? index + step : index]
            }
        }
        return result
    }

    func difference(_ x: Int, _ y: Int) -> Int { Int(gray[y * width + x]) - Int(thresholds[y >> 3 * columns + x >> 3]) }

    func difference(_ place: QRCodePoint) -> Double {
        let x = min(max(0, Int(place.x / scale)), width - 1), y = min(max(0, Int(place.y / scale)), height - 1)
        return value(place) - Double(thresholds[y >> 3 * columns + x >> 3])
    }

    func value(_ place: QRCodePoint) -> Double {
        let place = place / scale - 0.5
        let x = place.x > 0 ? min(place.x, Double(width - 1)) : 0, y = place.y > 0 ? min(place.y, Double(height - 1)) : 0
        let left = Int(x), top = Int(y), right = min(left + 1, width - 1), bottom = min(top + 1, height - 1), across = x - Double(left), along = y - Double(top)
        let upper = Double(gray[top * width + left]) * (1 - across) + Double(gray[top * width + right]) * across
        let lower = Double(gray[bottom * width + left]) * (1 - across) + Double(gray[bottom * width + right]) * across
        return upper * (1 - along) + lower * along
    }
}

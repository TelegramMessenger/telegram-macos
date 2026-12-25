public struct TIFFScaler {
    private let source: (width: Int, height: Int)
    private let target: (width: Int, height: Int)
    private var sums: [SIMD4<UInt64>]
    private var row = 0
    private var rowsLeft = 0
    private var rowCount = 0
    public private(set) var pixels: [UInt8]

    public init(from source: (width: Int, height: Int), to target: (width: Int, height: Int)) {
        (self.source, self.target) = (source, target)
        sums = source == target ? [] : [SIMD4<UInt64>](repeating: .zero, count: target.width)
        pixels = []
        pixels.reserveCapacity(target.width * target.height * 4)
        startRow()
    }

    private mutating func startRow() {
        rowCount = (row + 1) * source.height / target.height - row * source.height / target.height
        rowsLeft = rowCount
    }

    public mutating func append(_ line: [UInt8]) {
        if source == target { return pixels.append(contentsOf: line) }
        var start = 0, position = 0
        for column in 0 ..< target.width {
            let end = (column + 1) * source.width / target.width
            var sum = SIMD4<UInt32>.zero
            for _ in start ..< end {
                sum &+= SIMD4(UInt32(line[position]), UInt32(line[position + 1]), UInt32(line[position + 2]), UInt32(line[position + 3]))
                position += 4
            }
            sums[column] &+= SIMD4<UInt64>(truncatingIfNeeded: sum)
            start = end
        }
        rowsLeft -= 1
        guard rowsLeft == 0 else { return }
        for column in 0 ..< target.width {
            let count = UInt64(((column + 1) * source.width / target.width - column * source.width / target.width) * rowCount), sum = sums[column]
            for channel in 0 ..< 4 { pixels.append(UInt8(truncatingIfNeeded: sum[channel] / count)) }
            sums[column] = .zero
        }
        row += 1
        if row < target.height { startRow() }
    }

    public func enlarged(to size: (width: Int, height: Int)) -> [UInt8] {
        if size == target { return pixels }
        func steps(_ count: Int, _ length: Int) -> [(first: Int, second: Int, weight: Int)] {
            (0 ..< length).map {
                let place = max(0, ((2 * $0 + 1) * count * 256 / length - 256) / 2), first = min(count - 1, place / 256)
                return (first, min(count - 1, first + 1), place % 256)
            }
        }
        let columns = steps(target.width, size.width)
        var result: [UInt8] = []
        result.reserveCapacity(size.width * size.height * 4)
        for row in steps(target.height, size.height) {
            let first = row.first * target.width * 4, second = row.second * target.width * 4
            for column in columns {
                for channel in 0 ..< 4 {
                    let left = column.first * 4 + channel, right = column.second * 4 + channel
                    let top = Int(pixels[first + left]) * (256 - column.weight) + Int(pixels[first + right]) * column.weight
                    let bottom = Int(pixels[second + left]) * (256 - column.weight) + Int(pixels[second + right]) * column.weight
                    result.append(UInt8(truncatingIfNeeded: (top * (256 - row.weight) + bottom * row.weight + 32768) >> 16))
                }
            }
        }
        return result
    }

    public static func turned(_ pixels: [UInt8], width: Int, height: Int, orientation: Int) -> [UInt8] {
        guard orientation > 1 else { return pixels }
        let swaps = orientation > 4, size = swaps ? (height, width) : (width, height)
        let mirrorsX = [2, 3, 7, 8].contains(orientation), mirrorsY = [3, 4, 6, 7].contains(orientation)
        var result: [UInt8] = []
        result.reserveCapacity(pixels.count)
        for y in 0 ..< size.1 {
            for x in 0 ..< size.0 {
                let column = swaps ? y : x, line = swaps ? x : y
                let start = ((mirrorsY ? height - 1 - line : line) * width + (mirrorsX ? width - 1 - column : column)) * 4
                for channel in 0 ..< 4 { result.append(pixels[start + channel]) }
            }
        }
        return result
    }
}

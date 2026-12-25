public extension PlatformPixels {
    static func averaged(_ pixels: [UInt8], from source: (width: Int, height: Int), to target: (width: Int, height: Int), rounded: Bool) -> [UInt8] {
        let grid = PixelGrid(source: source, target: target, rounded: rounded)
        let tallest = source.height / target.height + 1, widest = source.width / target.width + 1
        return tallest <= 257 && tallest * widest <= 1 << 24 ? grid.averaged(pixels, UInt16.self, UInt32.self) : grid.averaged(pixels, UInt32.self, UInt64.self)
    }
}

private struct PixelGrid {
    let source: (width: Int, height: Int)
    let target: (width: Int, height: Int)
    let rounded: Bool

    func averaged<Line, Sum>(_ pixels: [UInt8], _: Line.Type, _: Sum.Type) -> [UInt8]
        where Line: FixedWidthInteger, Sum: FixedWidthInteger & SIMDScalar {
        precondition(min(source.width, source.height, target.width, target.height) > 0 && pixels.count == source.width * source.height * 4)
        let row = source.width * 4, narrow = max(1, source.width / target.width)
        let columns = spans(target.width, over: source.width)
        var line = [Line](repeating: 0, count: row)
        var result = [UInt8](repeating: 0, count: target.width * target.height * 4), output = 0
        for lines in spans(target.height, over: source.height) {
            for i in line.indices { line[i] = 0 }
            for y in lines.start ..< lines.start + lines.count {
                for (i, value) in zip(line.indices, pixels[y * row ..< (y + 1) * row]) { line[i] &+= Line(truncatingIfNeeded: value) }
            }
            let weights = (CellWeight<Sum>(lines.count * narrow, rounded: rounded), CellWeight<Sum>(lines.count * (narrow + 1), rounded: rounded))
            for column in columns {
                let weight = column.count == narrow ? weights.0 : weights.1
                var sum = SIMD4(repeating: weight.half)
                var x = column.start * 4
                for _ in 0 ..< column.count {
                    let alpha = line[x + 3]
                    sum &+= SIMD4(Sum(truncatingIfNeeded: line[x]), Sum(truncatingIfNeeded: line[x + 1]), Sum(truncatingIfNeeded: line[x + 2]), Sum(truncatingIfNeeded: alpha))
                    x += 4
                }
                let mean = weight.mean(sum)
                result[output + 3] = mean.w
                result[output] = mean.x
                result[output + 1] = mean.y
                result[output + 2] = mean.z
                output += 4
            }
        }
        return result
    }

    private func spans(_ count: Int, over length: Int) -> [(start: Int, count: Int)] {
        (0 ..< count).map { index in
            let start = index * length / count
            return (start, max(1, (index + 1) * length / count - start))
        }
    }
}

private struct CellWeight<Sum: FixedWidthInteger & SIMDScalar> {
    let size: Sum
    let half: Sum
    let share: Sum

    init(_ size: Int, rounded: Bool) {
        self.size = Sum(size)
        half = rounded ? self.size / 2 : 0
        share = size <= 256 ? Sum((1 << 24) / size + 1) : 0
    }

    @inline(__always)
    func mean(_ sum: SIMD4<Sum>) -> SIMD4<UInt8> {
        SIMD4(truncatingIfNeeded: share > 0 ? (sum &* share) &>> 24 : sum / size)
    }
}

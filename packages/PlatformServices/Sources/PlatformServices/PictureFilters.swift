import Foundation

struct PictureGaussian {
    let width: Int
    let height: Int
    let step: Int
    let border: Int
    private let weights: [Float]

    init?(width: Int, height: Int, sigma: CGFloat, cost: Int, reserve: (Int, Int) -> Bool) {
        guard sigma > 0, sigma <= 128 else { return nil }
        func padding(_ step: Int) -> Int {
            step == 1 ? 0 : (step == 2 ? 1 : 2)
        }
        func fits(_ step: Int) -> Bool {
            let scaled = sigma / CGFloat(step)
            guard scaled <= 64, step == 1 || scaled >= 1.5 else { return false }
            let edges = 2 * padding(step)
            let columns = (width + step - 1) / step + edges
            let rows = (height + step - 1) / step + edges
            let count = rows * columns
            let samples = step == 1 ? count : (rows + 1) * (columns + 1) * step * step
            let work = samples * cost + count * 2 * (1 + Int(ceil(3 * scaled)))
            return reserve(count * MemoryLayout<SIMD4<Float>>.stride, work)
        }
        guard let step = [1, 2, 4, 8, 16].first(where: fits) else { return nil }
        self.step = step
        border = padding(step)
        self.width = (width + step - 1) / step + 2 * border
        self.height = (height + step - 1) / step + 2 * border
        let resamplingVariance = Double(4 * step * step - 1) / 12
        let scaled = step == 1 ? Double(sigma) : sqrt(Double(sigma * sigma) - resamplingVariance) / Double(step)
        let radius = Int(ceil(3 * scaled))
        let taps = (0...radius).map { offset in
            let x = Double(offset) / scaled
            return exp(-0.5 * x * x)
        }
        let total = 1 + 2 * taps.dropFirst().reduce(0, +)
        weights = taps.map { Float($0 / total) }
    }

    func apply(pixel: (Int, Int) -> SIMD4<Float>) -> [SIMD4<Float>] {
        let radius = weights.count - 1
        var output = [SIMD4<Float>](repeating: .zero, count: width * height)
        var line = [SIMD4<Float>](repeating: .zero, count: max(width, height) + 2 * radius)
        func filter(length: Int, start: Int, stride: Int) {
            for i in 0..<radius {
                line[i] = line[radius]
                line[radius + length + i] = line[radius + length - 1]
            }
            for i in 0..<length {
                let center = i + radius
                var color = line[center] * weights[0]
                for k in 1...radius {
                    color += (line[center - k] + line[center + k]) * weights[k]
                }
                output[start + i * stride] = color
            }
        }
        if step > 1 { downsample(pixel: pixel, into: &output) }
        for y in 0..<height {
            for x in 0..<width { line[radius + x] = step == 1 ? pixel(x, y) : output[y * width + x] }
            filter(length: width, start: y * width, stride: 1)
        }
        for x in 0..<width {
            for y in 0..<height { line[radius + y] = output[y * width + x] }
            filter(length: height, start: x, stride: width)
        }
        return output
    }

    private func downsample(pixel: (Int, Int) -> SIMD4<Float>, into output: inout [SIMD4<Float>]) {
        let ramp = (0..<step).map { Float(2 * $0 + 1) / Float(2 * step * step) }
        for row in -1..<height {
            for dy in 0..<step {
                let y = (row - border) * step + step / 2 + dy
                var carry = SIMD4<Float>.zero
                for column in -1..<width {
                    let left = (column - border) * step + step / 2
                    var sum = carry
                    carry = .zero
                    for dx in 0..<step {
                        let sample = pixel(left + dx, y)
                        sum += sample * ramp[step - 1 - dx]
                        carry += sample * ramp[dx]
                    }
                    guard column >= 0 else { continue }
                    if row >= 0 { output[row * width + column] += sum * ramp[step - 1 - dy] }
                    if row + 1 < height { output[(row + 1) * width + column] += sum * ramp[dy] }
                }
            }
        }
    }
}

struct PictureColorCube {
    private let colors: [SIMD4<Float>]
    private let dimension: Int

    init?(_ data: Data, dimension: Int) {
        guard (2...128).contains(dimension), data.count == dimension * dimension * dimension * 16 else { return nil }
        func read(_ index: Int) -> Float {
            let low = UInt32(data[index]) | UInt32(data[index + 1]) << 8
            let high = UInt32(data[index + 2]) << 16 | UInt32(data[index + 3]) << 24
            return Float(bitPattern: low | high)
        }
        var entries: [SIMD4<Float>] = []
        entries.reserveCapacity(data.count / 16)
        for i in stride(from: data.startIndex, to: data.endIndex, by: 16) {
            let color = SIMD4(read(i), read(i + 4), read(i + 8), read(i + 12))
            guard (0...1).contains(color.w), (0...color.w).contains(color.x),
                  (0...color.w).contains(color.y), (0...color.w).contains(color.z) else { return nil }
            entries.append(color)
        }
        self.dimension = dimension
        colors = entries
    }

    func lookup(_ pixel: SIMD4<Float>) -> SIMD4<Float> {
        func coordinate(_ channel: Float) -> (Int, Float) {
            let value = min(1, max(0, channel)) * Float(dimension - 1)
            let cell = min(dimension - 2, Int(value))
            return (cell, value - Float(cell))
        }
        let (r, x) = coordinate(pixel.x), (g, y) = coordinate(pixel.y), (b, z) = coordinate(pixel.z)
        func row(_ index: Int) -> SIMD4<Float> {
            colors[index] + (colors[index + 1] - colors[index]) * x
        }
        func plane(_ index: Int) -> SIMD4<Float> {
            let first = row(index)
            return first + (row(index + dimension) - first) * y
        }
        let index = (b * dimension + g) * dimension + r
        let first = plane(index)
        return first + (plane(index + dimension * dimension) - first) * z
    }
}

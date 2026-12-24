import Foundation

struct PictureGaussian {
    let width: Int
    let height: Int
    let step: Int
    let border: Int
    let weights: [Float]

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
        var line = [SIMD4<Float>](repeating: .zero, count: width + 2 * radius)
        if step > 1 { downsample(pixel: pixel, into: &output) }
        for y in 0..<height {
            for x in 0..<width { line[radius + x] = step == 1 ? pixel(x, y) : output[y * width + x] }
            for i in 0..<radius {
                line[i] = line[radius]
                line[radius + width + i] = line[radius + width - 1]
            }
            filter(line, length: width, dest: y * width, center: radius, stride: 1, into: &output)
        }
        let tile = min(width, 16)
        let window = 2 * radius + 1
        var ring = [SIMD4<Float>](repeating: .zero, count: 2 * window * tile)
        func load(_ row: Int, _ slot: Int, length: Int, start: Int) {
            let target = slot * tile
            let source = row * width + start
            for x in 0..<length {
                let value = output[source + x]
                ring[target + x] = value
                ring[target + window * tile + x] = value
            }
        }
        var start = 0
        while start < width {
            let length = min(tile, width - start)
            for t in -radius...radius {
                load(min(height - 1, max(0, t)), t < 0 ? t + window : t, length: length, start: start)
            }
            for y in 0..<height {
                if y > 0 {
                    let t = y + radius
                    load(min(height - 1, t), t % window, length: length, start: start)
                }
                let slot = y % window
                let center = (slot + (slot < radius ? window : 0)) * tile
                filter(ring, length: length, dest: y * width + start, center: center, stride: tile, into: &output)
            }
            start += length
        }
        return output
    }

    private func filter(_ source: [SIMD4<Float>], length: Int, dest: Int, center: Int, stride: Int, into output: inout [SIMD4<Float>]) {
        let radius = weights.count - 1
        let w0 = weights[0]
        var i = 0
        while i + 8 <= length {
            let c = center + i
            var a0 = source[c] * w0, a1 = source[c + 1] * w0, a2 = source[c + 2] * w0, a3 = source[c + 3] * w0
            var a4 = source[c + 4] * w0, a5 = source[c + 5] * w0, a6 = source[c + 6] * w0, a7 = source[c + 7] * w0
            var offset = stride
            for k in 1...radius {
                let w = weights[k]
                a0 += (source[c - offset] + source[c + offset]) * w
                a1 += (source[c - offset + 1] + source[c + offset + 1]) * w
                a2 += (source[c - offset + 2] + source[c + offset + 2]) * w
                a3 += (source[c - offset + 3] + source[c + offset + 3]) * w
                a4 += (source[c - offset + 4] + source[c + offset + 4]) * w
                a5 += (source[c - offset + 5] + source[c + offset + 5]) * w
                a6 += (source[c - offset + 6] + source[c + offset + 6]) * w
                a7 += (source[c - offset + 7] + source[c + offset + 7]) * w
                offset += stride
            }
            let d = dest + i
            output[d] = a0; output[d + 1] = a1; output[d + 2] = a2; output[d + 3] = a3
            output[d + 4] = a4; output[d + 5] = a5; output[d + 6] = a6; output[d + 7] = a7
            i += 8
        }
        while i < length {
            let c = center + i
            var color = source[c] * w0
            var offset = stride
            for k in 1...radius {
                color += (source[c - offset] + source[c + offset]) * weights[k]
                offset += stride
            }
            output[dest + i] = color
            i += 1
        }
    }

    func downsample(pixel: (Int, Int) -> SIMD4<Float>, into output: inout [SIMD4<Float>]) {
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
    let colors: [SIMD4<Float>]
    let dimension: Int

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
        let scale = Float(dimension - 1)
        let red = min(1, max(0, pixel.x)) * scale
        let green = min(1, max(0, pixel.y)) * scale
        let blue = min(1, max(0, pixel.z)) * scale
        let r = min(dimension - 2, Int(red)), g = min(dimension - 2, Int(green)), b = min(dimension - 2, Int(blue))
        let x = red - Float(r), y = green - Float(g), z = blue - Float(b)
        let index = (b * dimension + g) * dimension + r
        let nextRow = index + dimension
        let plane = index + dimension * dimension
        let first = colors[index] + (colors[index + 1] - colors[index]) * x
        let middle = first + (colors[nextRow] + (colors[nextRow + 1] - colors[nextRow]) * x - first) * y
        let low = colors[plane] + (colors[plane + 1] - colors[plane]) * x
        let high = low + (colors[plane + dimension] + (colors[plane + dimension + 1] - colors[plane + dimension]) * x - low) * y
        return middle + (high - middle) * z
    }
}

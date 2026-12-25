import Foundation

extension SIMD4 where Scalar == Float {
    func limited(from low: Float = 0, to high: Float = 1) -> Self {
        let raised = Self(repeating: low).replacing(with: self, where: self .>= low)
        return Self(repeating: high).replacing(with: raised, where: raised .< high)
    }
}

protocol PictureFilter {
    mutating func apply(_ pixel: SIMD4<Float>, _ x: CGFloat, _ y: CGFloat) -> SIMD4<Float>
}

extension PictureFilter {
    mutating func apply(_ line: inout [SIMD4<Float>], _ first: CGFloat, _ y: CGFloat) {
        for i in line.indices { line[i] = apply(line[i], first + CGFloat(i) + 0.5, y) }
    }
}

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

struct PictureCurve {
    private let segments: [SIMD4<Float>]

    init(_ a: Float, _ b: Float, _ c: Float, _ d: Float, _ e: Float) {
        let left = a - 2 * b + c, middle = b - 2 * c + d, right = c - 2 * d + e
        let centre = (4 * middle - left - right) / 14
        let first = (left - centre) / 4, last = (right - centre) / 4
        segments = [SIMD4(a, b, 0, first), SIMD4(b, c, first, centre), SIMD4(c, d, centre, last), SIMD4(d, e, last, 0)]
    }

    func value(_ input: Float) -> Float {
        let x = min(1, max(0, input)) * 4, index = min(3, Int(x))
        let p = segments[index], t = x - Float(index), u = 1 - t
        return u * (p.x + (u * u - 1) * p.z) + t * (p.y + (t * t - 1) * p.w)
    }
}

struct PictureHighlightsAndShadows {
    private let contrast: Float
    private let darken: Bool
    private let saturation: SIMD3<Float>
    private let response: [SIMD4<Float>]

    init(highlights: Float, shadows: Float) {
        func sample(_ position: Float, _ values: [Float]) -> Float {
            let x = position * Float(values.count - 1)
            let i = min(values.count - 2, Int(x))
            return values[i] + (values[i + 1] - values[i]) * (x - Float(i))
        }
        let lift = max(0, shadows)
        darken = shadows < 0
        contrast = sample(abs(shadows), [0, 0.003, 0.018, 0.037, 0.05, 0.0625, 0.075, 0.0875, 0.1])
        saturation = SIMD3(0.17, 0.083, 0.026) - SIMD3(0.115, 0.027, 0.026) * lift
        let black = darken ? 0 : contrast / 2
        let dark = sample(lift, [0, 0.008, 0.037, 0.084, 0.117, 0.154, 0.199, 0.233, 0.247])
        let middle = sample(lift, [0, 0.024, 0.092, 0.179, 0.238, 0.34, 0.457, 0.532, 0.552])
        let bright = sample(lift, [0, 0.039, 0.138, 0.241, 0.298, 0.397, 0.537, 0.65, 0.683])
        let shadow = PictureCurve(black, dark, middle, bright, bright)
        let blend = 0.27 - 0.09 * lift
        let gain = sample(highlights, [0.5712, 0.716, 0.8503, 0.9367, 0.9744, 0.9841, 0.9901, 0.9975, 1])
        let offset = max(0, (1 - highlights) * (0.07 - 0.1 * highlights))
        let weights: [Float] = [0, 0.0072, 0.0625, 0.1763, 0.3308, 0.4937, 0.6495, 0.8185, 1]
        response = (0...256).map { index in
            let x = Float(index) / 256, toe = x * 16
            let up = toe < 1 ? black + (dark - black) * toe * (1 + 0.45 * lift * (1 - toe)) : shadow.value(x.squareRoot())
            let down = offset + x - gain * pow(x, 2 - highlights)
            let chroma = blend + (1 - blend) * pow(x, 0.9 - 0.43 * lift)
            return SIMD4(up * (1 - x) * (1 - x), sample(x, weights), down, chroma)
        }
    }

    private func lookup(_ value: Float) -> SIMD4<Float> {
        let x = min(1, max(0, value)) * 256, i = min(255, Int(x))
        return response[i] + (response[i + 1] - response[i]) * (x - Float(i))
    }

    func apply(_ color: SIMD4<Float>, linear: Bool) -> SIMD4<Float> {
        let peak = min(1, max(max(max(0, color.x), color.y), color.z))
        guard peak > 0 else { return SIMD4(0, 0, 0, 1) }
        let weights = lookup(peak)
        func normalized(_ c: Float) -> Float { min(peak, max(0, c)) / peak }
        let rgb = SIMD3(normalized(color.x), normalized(color.y), normalized(color.z))
        let bias = (rgb - 1) * saturation
        let shift = (bias.x + bias.y + bias.z) * min(1, peak * 32)
        let green = max(0, rgb.y - 0.5 * rgb.x - 0.25 * rgb.z)
        let amount = darken ? min(contrast, 1.7 * peak) * (1 - 0.3 * green) : contrast
        func channel(_ c: Float, _ ratio: Float) -> Float {
            if linear && c < 0 { return c }
            let base = c - lookup(c).z * weights.y
            let lift = weights.x * (lookup(ratio).w + shift)
            let result = max(0, base + amount * (base - 0.5) + lift)
            return linear && result.isFinite ? result : min(1, result)
        }
        return SIMD4(channel(color.x, rgb.x), channel(color.y, rgb.y), channel(color.z, rgb.z), 1)
    }
}

struct PictureWhiteBalance {
    private let red, green, blue: SIMD4<Float>

    init?(neutral: Double, target: Double) {
        guard (1667...25000).contains(neutral), (1667...25000).contains(target) else { return nil }
        let ratio = Self.bradford(target) / Self.bradford(neutral)
        func adapt(_ cones: SIMD3<Double>) -> SIMD4<Float> {
            let v = cones * ratio
            let r = 2.53844798 * v.x - 1.29348257 * v.y - 0.04024325 * v.z
            let g = -0.14600037 * v.x + 1.11662241 * v.y - 0.02232852 * v.z
            let b = -0.04228838 * v.x - 0.07159007 * v.y + 1.02250731 * v.z
            return SIMD4(Float(r), Float(g), Float(b), 0)
        }
        red = adapt(SIMD3(0.42265804, 0.05569080, 0.02137924))
        green = adapt(SIMD3(0.49135664, 0.96155621, 0.08764392))
        blue = adapt(SIMD3(0.02736450, 0.02318937, 0.98074343))
    }

    private static func bradford(_ kelvin: Double) -> SIMD3<Double> {
        let t = 1000 / kelvin
        let x = kelvin <= 4000
            ? ((-0.2661239 * t - 0.2343589) * t + 0.8776956) * t + 0.179910
            : ((-3.0258469 * t + 2.1070379) * t + 0.2226347) * t + 0.24039
        let y: Double
        if kelvin <= 2222 { y = ((-1.1063814 * x - 1.34811020) * x + 2.18555832) * x - 0.20219683 }
        else if kelvin <= 4000 { y = ((-0.9549476 * x - 1.37418593) * x + 2.09137015) * x - 0.16748867 }
        else { y = ((3.0817580 * x - 5.8733867) * x + 3.75112997) * x - 0.37001483 }
        let a = x / y, b = (1 - x - y) / y
        return SIMD3(0.8951 * a + 0.2664 - 0.1614 * b, -0.7502 * a + 1.7135 + 0.0367 * b, 0.0389 * a - 0.0685 + 1.0296 * b)
    }

    func apply(_ color: SIMD4<Float>, linear: Bool) -> SIMD4<Float> {
        let result = red * color.x + green * color.y + blue * color.z
        func channel(_ c: Float) -> Float { linear && c.isFinite ? c : min(1, max(0, c)) }
        return SIMD4(channel(result.x), channel(result.y), channel(result.z), 1)
    }
}

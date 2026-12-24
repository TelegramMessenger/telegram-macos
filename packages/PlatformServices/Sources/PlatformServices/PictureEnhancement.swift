import Foundation

struct PictureEnhancement {
    static let sampleSide = 256
    private static let resolution = 1024
    private let curve: [Float]
    private let shadows: Float
    private let vibrance: Float

    init?(_ image: PlatformImage, encode: (Float) -> Float, decode: (Float) -> Float) {
        let width = image.width
        guard (1 ... Self.sampleSide).contains(width), (1 ... Self.sampleSide).contains(image.height),
              let pixels = image.pixels?.premultipliedRGBA, pixels.count == width * image.height * 4 else { return nil }
        var histogram = [Int](repeating: 0, count: 256)
        var samples = 0, chroma = 0
        var above = [Int](repeating: -1, count: width)
        var left = -1, detail = 0
        func edge(_ current: Int, _ previous: Int) -> Int {
            guard previous >= 0 else { return 0 }
            let change = max(0, abs(current - previous) - 3)
            return change * change
        }
        for i in stride(from: pixels.startIndex, to: pixels.endIndex, by: 4) {
            let alpha = Int(pixels[i + 3])
            let x = ((i - pixels.startIndex) / 4) % width
            if x == 0 { left = -1 }
            guard alpha > 0 else {
                left = -1
                above[x] = -1
                continue
            }
            var low = alpha, high = 0
            for channel in 0 ..< 3 {
                let value = min(alpha, Int(pixels[i + channel]))
                histogram[value] += 1
                low = min(low, value)
                high = max(high, value)
            }
            let brightness = (Int(pixels[i]) + 2 * Int(pixels[i + 1]) + Int(pixels[i + 2])) / 4
            detail += edge(brightness, left) + edge(brightness, above[x])
            left = brightness
            above[x] = brightness
            chroma += high - low
            samples += 1
        }
        guard samples > 0 else { return nil }
        func quantile(_ fraction: Double) -> Float {
            var remaining = Int(Double(3 * samples - 1) * fraction)
            for i in histogram.indices {
                remaining -= histogram[i]
                if remaining < 0 { return Float(i) / 255 }
            }
            return 1
        }
        let low = quantile(0.001), mid = quantile(0.5), high = quantile(0.999)
        let black = low * max(0.6, 1 - 0.8 * low)
        let white = 1 - (1 - high) * max(0.3, 0.1 + 0.4 * high)
        let lower = quantile(0.25), upper = quantile(0.75)
        let span = white - black
        let range = Int((low * 255).rounded())...Int((high * 255).rounded())
        let gaps = histogram[range].filter { $0 == 0 }.count
        let contrast = Float(detail) / Float(samples)
        let continuity = max(0, 1 - Float(gaps) / 3)
        let saturation = Float(chroma) / Float(samples * 255)
        let clipped = min(histogram[0], histogram[255])
        let headroom = max(0, 1 - 10 * Float(clipped) / Float(samples))
        let weight = max(continuity, min(1, saturation * 2))
        shadows = 0.6 * weight * headroom / (1 + contrast)
        vibrance = max(0, 0.22 - 0.5 * saturation)
        func adjust(_ x: Float, _ start: Float, _ end: Float, _ quartile: Float) -> Float {
            guard end > start else { return start }
            let t = min(1, max(0, (x - start) / (end - start)))
            let bias = 0.5 - (quartile - start) / (end - start)
            let bend = x < mid ? min(0, bias) : max(0, bias)
            return start + (end - start) * (t + bend * t * (1 - t))
        }
        curve = (0 ... Self.resolution).map { index in
            let x = encode(Float(index) / Float(Self.resolution))
            let y = x < mid ? adjust(x, black, mid, lower) : adjust(x, mid, white, upper)
            return decode(min(1, max(0, (y - black) / span)))
        }
    }

    func apply(_ color: SIMD4<Float>) -> SIMD4<Float> {
        func tone(_ value: Float) -> Float {
            let x = min(1, max(0, value)) * Float(Self.resolution)
            let i = min(Self.resolution - 1, Int(x))
            return curve[i] + (curve[i + 1] - curve[i]) * (x - Float(i))
        }
        let r = tone(color.x), g = tone(color.y), b = tone(color.z)
        let peak = max(r, g, b)
        let gain = 1 + shadows * (1 - peak) / (0.5 + peak)
        let gray = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let amount = vibrance * (1 - peak + min(r, g, b))
        func channel(_ value: Float) -> Float {
            min(1, max(0, gain * (value + (value - gray) * amount)))
        }
        return SIMD4(channel(r), channel(g), channel(b), 1)
    }
}

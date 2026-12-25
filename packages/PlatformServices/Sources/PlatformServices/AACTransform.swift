import Foundation

enum AACWindowSequence: Int {
    case long, start, short, stop
}

enum AACWindowShape: Int {
    case sine, kaiser
}

struct AACTransform {
    static let frame = 1024
    static let shortFrame = 128
    static let shortWindows = 8

    private static let flat = (frame - shortFrame) / 2
    private let sine = (0 ..< frame).map { Float(sin(Double.pi / Double(2 * frame) * (Double($0) + 0.5))) }
    private let kaiser = Self.kaiser(frame, 4)
    private let short = Self.kaiser(shortFrame, 6)
    private let steep = [Float](repeating: 0, count: flat) + Self.kaiser(shortFrame, 6) + [Float](repeating: 1, count: flat)
    private var longCosine = CosineTransform(size: frame)
    private var shortCosine = CosineTransform(size: shortFrame)
    private var windowed = [Float](repeating: 0, count: 2 * frame)

    mutating func spectrum(of samples: [Float], sequence: AACWindowSequence, shapes: (left: AACWindowShape, right: AACWindowShape)) -> [Float] {
        var lines = [Float](repeating: 0, count: Self.frame)
        guard sequence == .short else {
            let left = sequence == .stop ? steep : slope(shapes.left), right = sequence == .start ? steep : slope(shapes.right)
            for index in 0 ..< Self.frame {
                let mirrored = 2 * Self.frame - 1 - index
                windowed[index] = samples[index] * left[index]
                windowed[mirrored] = samples[mirrored] * right[index]
            }
            longCosine.transform(windowed, into: &lines, at: 0)
            return lines
        }
        for window in 0 ..< Self.shortWindows {
            let start = Self.flat + window * Self.shortFrame
            for index in 0 ..< Self.shortFrame {
                let mirrored = 2 * Self.shortFrame - 1 - index
                windowed[index] = samples[start + index] * short[index]
                windowed[mirrored] = samples[start + mirrored] * short[index]
            }
            shortCosine.transform(windowed, into: &lines, at: window * Self.shortFrame)
        }
        return lines
    }

    private func slope(_ shape: AACWindowShape) -> [Float] { shape == .sine ? sine : kaiser }

    private static func kaiser(_ size: Int, _ alpha: Double) -> [Float] {
        let weights = (0 ... size).map { KaiserWindow.weight(2 * Double($0) / Double(size) - 1, shape: Double.pi * alpha) }
        let total = weights.reduce(0, +)
        var sum = 0.0
        return weights.dropLast().map { weight in
            sum += weight
            return Float((sum / total).squareRoot())
        }
    }
}

private struct CosineTransform {
    private struct Points {
        var real: SIMD4<Float>
        var imaginary: SIMD4<Float>

        @inline(__always)
        static func + (a: Points, b: Points) -> Points { Points(real: a.real + b.real, imaginary: a.imaginary + b.imaginary) }

        @inline(__always)
        static func - (a: Points, b: Points) -> Points { Points(real: a.real - b.real, imaginary: a.imaginary - b.imaginary) }

        @inline(__always)
        static func * (a: Points, b: Points) -> Points {
            Points(real: a.real * b.real - a.imaginary * b.imaginary, imaginary: a.real * b.imaginary + a.imaginary * b.real)
        }
    }

    private let size: Int
    private let twiddles: [Points]
    private let roots: [Points]
    private var points: [Points]
    private var spare: [Points]

    init(size: Int) {
        self.size = size
        let half = size / 2
        twiddles = Self.roots(half / 4) { -($0 + 0.125) / Double(2 * size) }
        roots = Self.roots(half / 8) { -$0 / Double(half) }
        points = [Points](repeating: Points(real: .zero, imaginary: .zero), count: half / 4)
        spare = points
    }

    private static func roots(_ count: Int, turns: (Double) -> Double) -> [Points] {
        (0 ..< count).map { group in
            let angles = (0 ..< 4).map { 2 * Double.pi * turns(Double(4 * group + $0)) }
            return Points(real: SIMD4(angles.map { Float(cos($0)) }), imaginary: SIMD4(angles.map { Float(sin($0)) }))
        }
    }

    @inline(__always)
    private static func everySecond(_ input: [Float], from start: Int) -> SIMD4<Float> {
        SIMD4(input[start], input[start + 2], input[start + 4], input[start + 6])
    }

    @inline(__always)
    private static func everySecond(_ input: [Float], downFrom start: Int) -> SIMD4<Float> {
        SIMD4(input[start], input[start - 2], input[start - 4], input[start - 6])
    }

    mutating func transform(_ input: [Float], into output: inout [Float], at start: Int) {
        let half = size / 2, groups = size / 16
        for group in 0 ..< groups {
            let low = 8 * group
            let first = Points(real: -Self.everySecond(input, downFrom: 3 * half - 1 - low) - Self.everySecond(input, from: 3 * half + low),
                               imaginary: Self.everySecond(input, downFrom: half - 1 - low) - Self.everySecond(input, from: half + low))
            let second = Points(real: Self.everySecond(input, from: low) - Self.everySecond(input, downFrom: size - 1 - low),
                                imaginary: -Self.everySecond(input, from: size + low) - Self.everySecond(input, downFrom: 2 * size - 1 - low))
            points[group] = first * twiddles[group]
            points[groups + group] = second * twiddles[groups + group]
        }
        turn()
        for group in 0 ..< 2 * groups {
            let turned = points[group] * twiddles[group], rising = 2 * turned.real, falling = -2 * turned.imaginary
            for lane in 0 ..< 4 {
                output[start + 8 * group + 2 * lane] = rising[lane]
                output[start + size - 1 - 8 * group - 2 * lane] = falling[lane]
            }
        }
    }

    private mutating func turn() {
        let half = points.count / 2
        for group in 0 ..< half {
            let sum = points[group] + points[half + group], turned = (points[group] - points[half + group]) * roots[group]
            let (low, high) = Self.woven(sum.real, turned.real), (lower, higher) = Self.woven(sum.imaginary, turned.imaginary)
            spare[2 * group] = Points(real: low, imaginary: lower)
            spare[2 * group + 1] = Points(real: high, imaginary: higher)
        }
        swap(&points, &spare)
        for group in 0 ..< half {
            let real = roots[group].real, imaginary = roots[group].imaginary
            let root = Points(real: SIMD4(real.x, real.x, real.z, real.z), imaginary: SIMD4(imaginary.x, imaginary.x, imaginary.z, imaginary.z))
            let sum = points[group] + points[half + group], turned = (points[group] - points[half + group]) * root
            spare[2 * group] = Points(real: SIMD4(lowHalf: sum.real.lowHalf, highHalf: turned.real.lowHalf),
                                      imaginary: SIMD4(lowHalf: sum.imaginary.lowHalf, highHalf: turned.imaginary.lowHalf))
            spare[2 * group + 1] = Points(real: SIMD4(lowHalf: sum.real.highHalf, highHalf: turned.real.highHalf),
                                          imaginary: SIMD4(lowHalf: sum.imaginary.highHalf, highHalf: turned.imaginary.highHalf))
        }
        swap(&points, &spare)
        var stride = 1
        while stride <= half {
            for group in 0 ..< half {
                let start = group & ~(stride - 1), corner = roots[start], first = points[group], second = points[half + group]
                spare[start + group] = first + second
                spare[start + stride + group] = (first - second) * Points(real: SIMD4(repeating: corner.real.x), imaginary: SIMD4(repeating: corner.imaginary.x))
            }
            swap(&points, &spare)
            stride *= 2
        }
    }

    @inline(__always)
    private static func woven(_ first: SIMD4<Float>, _ second: SIMD4<Float>) -> (SIMD4<Float>, SIMD4<Float>) {
        (SIMD4(first.x, second.x, first.y, second.y), SIMD4(first.z, second.z, first.w, second.w))
    }
}

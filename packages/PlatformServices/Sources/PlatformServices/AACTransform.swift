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
    private var longCosine = CosineTransform(size: frame)
    private var shortCosine = CosineTransform(size: shortFrame)
    private var windowed = [Float](repeating: 0, count: 2 * frame)

    mutating func spectrum(of samples: [Float], sequence: AACWindowSequence, shapes: (left: AACWindowShape, right: AACWindowShape)) -> [Float] {
        var lines = [Float](repeating: 0, count: Self.frame)
        guard sequence == .short else {
            let left = sequence == .stop ? short : slope(shapes.left), right = sequence == .start ? short : slope(shapes.right)
            for index in 0 ..< Self.frame {
                let mirrored = 2 * Self.frame - 1 - index
                windowed[index] = samples[index] * Self.weight(left, index)
                windowed[mirrored] = samples[mirrored] * Self.weight(right, index)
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

    private static func weight(_ slope: [Float], _ index: Int) -> Float {
        guard slope.count == shortFrame else { return slope[index] }
        return index < flat ? 0 : index < flat + shortFrame ? slope[index - flat] : 1
    }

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
    private let size: Int
    private let twiddles: [SIMD2<Float>]
    private let roots: [SIMD2<Float>]
    private var points: [SIMD2<Float>]
    private var spare: [SIMD2<Float>]

    init(size: Int) {
        self.size = size
        let half = size / 2
        twiddles = (0 ..< half).map { Self.root(-(Double($0) + 0.125) / Double(2 * size)) }
        roots = (0 ..< half / 2).map { Self.root(-Double($0) / Double(half)) }
        points = [SIMD2<Float>](repeating: .zero, count: half)
        spare = points
    }

    private static func root(_ turns: Double) -> SIMD2<Float> {
        SIMD2(Float(cos(2 * Double.pi * turns)), Float(sin(2 * Double.pi * turns)))
    }

    private static func product(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> SIMD2<Float> {
        a * b.x + SIMD2(a.y, a.x) * SIMD2(-b.y, b.y)
    }

    mutating func transform(_ input: [Float], into output: inout [Float], at start: Int) {
        let half = size / 2, quarter = size / 4
        for index in 0 ..< quarter {
            let low = 2 * index
            let first = SIMD2(-input[3 * half - 1 - low] - input[3 * half + low], input[half - 1 - low] - input[half + low])
            let second = SIMD2(input[low] - input[size - 1 - low], -input[size + low] - input[2 * size - 1 - low])
            points[index] = Self.product(first, twiddles[index])
            points[quarter + index] = Self.product(second, twiddles[quarter + index])
        }
        turn()
        for index in 0 ..< half {
            let point = Self.product(points[index], twiddles[index])
            output[start + 2 * index] = 2 * point.x
            output[start + size - 1 - 2 * index] = -2 * point.y
        }
    }

    private static func turn(_ points: [SIMD2<Float>], into turned: inout [SIMD2<Float>], _ roots: [SIMD2<Float>], blocks: Int, stride: Int) {
        let half = blocks * stride
        precondition(points.count == 2 * half && turned.count == 2 * half)
        for block in 0 ..< blocks {
            let start = block * stride, root = roots[start]
            for index in start ..< start + stride {
                let first = points[index], second = points[index + half]
                turned[index + start] = first + second
                turned[index + start + stride] = product(first - second, root)
            }
        }
    }

    private mutating func turn() {
        let half = points.count / 2
        var (blocks, stride) = (half, 1)
        while blocks > 0 {
            Self.turn(points, into: &spare, roots, blocks: blocks, stride: stride)
            swap(&points, &spare)
            blocks /= 2
            stride *= 2
        }
    }
}

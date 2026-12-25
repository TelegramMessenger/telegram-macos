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
    private static let sine = ContiguousArray((0 ..< frame).map { Float(sin(Double.pi / Double(2 * frame) * (Double($0) + 0.5))) })
    private static let kaiserLong = ContiguousArray(Self.kaiser(frame, 4))
    private static let short = ContiguousArray(Self.kaiser(shortFrame, 6))
    private static let steep = ContiguousArray([Float](repeating: 0, count: flat) + Array(short) + [Float](repeating: 1, count: flat))
    private static let longTables = CosineTables(size: frame)
    private static let shortTables = CosineTables(size: shortFrame)

    private var longCosine = CosineTransform(tables: longTables)
    private var shortCosine = CosineTransform(tables: shortTables)

    mutating func spectrum(of samples: [Float], sequence: AACWindowSequence, shapes: (left: AACWindowShape, right: AACWindowShape), into lines: inout [Float]) {
        if lines.count != Self.frame { lines = [Float](repeating: 0, count: Self.frame) }
        guard sequence == .short else {
            let left = sequence == .stop ? Self.steep : Self.slope(shapes.left), right = sequence == .start ? Self.steep : Self.slope(shapes.right)
            longCosine.transformWindowed(samples, base: 0, left: left, right: right, into: &lines, at: 0)
            return
        }
        let shortWindow = Self.short
        for window in 0 ..< Self.shortWindows {
            shortCosine.transformWindowed(samples, base: Self.flat + window * Self.shortFrame, left: shortWindow, right: shortWindow, into: &lines, at: window * Self.shortFrame)
        }
    }

    private static func slope(_ shape: AACWindowShape) -> ContiguousArray<Float> { shape == .sine ? sine : kaiserLong }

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

private struct CosinePoints {
    var real: SIMD4<Float>
    var imaginary: SIMD4<Float>

    @inline(__always)
    static func + (a: CosinePoints, b: CosinePoints) -> CosinePoints {
        CosinePoints(real: a.real + b.real, imaginary: a.imaginary + b.imaginary)
    }

    @inline(__always)
    static func - (a: CosinePoints, b: CosinePoints) -> CosinePoints {
        CosinePoints(real: a.real - b.real, imaginary: a.imaginary - b.imaginary)
    }

    @inline(__always)
    static func * (a: CosinePoints, b: CosinePoints) -> CosinePoints {
        CosinePoints(real: a.real * b.real - a.imaginary * b.imaginary, imaginary: a.real * b.imaginary + a.imaginary * b.real)
    }
}

private final class CosineTables {
    let size: Int
    let twiddles: ContiguousArray<CosinePoints>
    let roots: ContiguousArray<CosinePoints>
    let secondStageRoots: ContiguousArray<CosinePoints>
    let scalarRoots: ContiguousArray<CosinePoints>

    init(size: Int) {
        self.size = size
        let half = size / 2
        let twiddles = Self.makeRoots(half / 4) { -($0 + 0.125) / Double(2 * size) }
        let roots = Self.makeRoots(half / 8) { -$0 / Double(half) }
        self.twiddles = twiddles
        self.roots = roots
        secondStageRoots = ContiguousArray(roots.map { root in
            CosinePoints(real: SIMD4(root.real.x, root.real.x, root.real.z, root.real.z),
                         imaginary: SIMD4(root.imaginary.x, root.imaginary.x, root.imaginary.z, root.imaginary.z))
        })
        scalarRoots = ContiguousArray(roots.map { root in
            CosinePoints(real: SIMD4(repeating: root.real.x), imaginary: SIMD4(repeating: root.imaginary.x))
        })
    }

    private static func makeRoots(_ count: Int, turns: (Double) -> Double) -> ContiguousArray<CosinePoints> {
        ContiguousArray((0 ..< count).map { group in
            let angles = (0 ..< 4).map { 2 * Double.pi * turns(Double(4 * group + $0)) }
            return CosinePoints(real: SIMD4(angles.map { Float(cos($0)) }), imaginary: SIMD4(angles.map { Float(sin($0)) }))
        })
    }
}

private struct CosineTransform {
    private let tables: CosineTables
    private var points: ContiguousArray<CosinePoints>
    private var spare: ContiguousArray<CosinePoints>

    init(tables: CosineTables) {
        self.tables = tables
        let count = tables.size / 8
        points = ContiguousArray(repeating: CosinePoints(real: .zero, imaginary: .zero), count: count)
        spare = points
    }

    @inline(__always)
    private static func up(_ samples: [Float], _ base: Int, _ window: borrowing ContiguousArray<Float>, _ index: Int) -> SIMD4<Float> {
        SIMD4(samples[base + index], samples[base + index + 2], samples[base + index + 4], samples[base + index + 6])
            * SIMD4(window[index], window[index + 2], window[index + 4], window[index + 6])
    }

    @inline(__always)
    private static func down(_ samples: [Float], _ base: Int, _ window: borrowing ContiguousArray<Float>, _ index: Int) -> SIMD4<Float> {
        SIMD4(samples[base + index], samples[base + index - 2], samples[base + index - 4], samples[base + index - 6])
            * SIMD4(window[index], window[index - 2], window[index - 4], window[index - 6])
    }

    @inline(__always)
    private static func upMirrored(_ samples: [Float], _ base: Int, _ size2: Int, _ window: borrowing ContiguousArray<Float>, _ index: Int) -> SIMD4<Float> {
        let m = size2 - 1 - index
        return SIMD4(samples[base + index], samples[base + index + 2], samples[base + index + 4], samples[base + index + 6])
            * SIMD4(window[m], window[m - 2], window[m - 4], window[m - 6])
    }

    @inline(__always)
    private static func downMirrored(_ samples: [Float], _ base: Int, _ size2: Int, _ window: borrowing ContiguousArray<Float>, _ index: Int) -> SIMD4<Float> {
        let m = size2 - 1 - index
        return SIMD4(samples[base + index], samples[base + index - 2], samples[base + index - 4], samples[base + index - 6])
            * SIMD4(window[m], window[m + 2], window[m + 4], window[m + 6])
    }

    mutating func transformWindowed(_ samples: [Float], base: Int, left: borrowing ContiguousArray<Float>, right: borrowing ContiguousArray<Float>, into output: inout [Float], at start: Int) {
        let size = tables.size, size2 = 2 * size, half = size / 2, groups = size / 16
        let twiddles = tables.twiddles
        precondition(base >= 0 && base + size2 <= samples.count && left.count == size && right.count == size && points.count == 2 * groups && twiddles.count == 2 * groups && start >= 0 && start + size <= output.count)
        for group in 0 ..< groups {
            let low = 8 * group
            let first = CosinePoints(
                real: -Self.downMirrored(samples, base, size2, right, 3 * half - 1 - low) - Self.upMirrored(samples, base, size2, right, 3 * half + low),
                imaginary: Self.down(samples, base, left, half - 1 - low) - Self.up(samples, base, left, half + low)
            )
            let second = CosinePoints(
                real: Self.up(samples, base, left, low) - Self.down(samples, base, left, size - 1 - low),
                imaginary: -Self.upMirrored(samples, base, size2, right, size + low) - Self.downMirrored(samples, base, size2, right, size2 - 1 - low)
            )
            points[group] = first * twiddles[group]
            points[groups + group] = second * twiddles[groups + group]
        }
        turn()
        for group in 0 ..< groups {
            let first = points[group], second = points[groups + group]
            let low = (first + second) * twiddles[group]
            let high = (first - second) * twiddles[groups + group]
            let r0 = 2 * low.real, f0 = -2 * low.imaginary
            let r1 = 2 * high.real, f1 = -2 * high.imaginary
            let rs0 = start + 8 * group, fs0 = start + size - 1 - 8 * group
            output[rs0] = r0.x; output[fs0] = f0.x
            output[rs0 + 2] = r0.y; output[fs0 - 2] = f0.y
            output[rs0 + 4] = r0.z; output[fs0 - 4] = f0.z
            output[rs0 + 6] = r0.w; output[fs0 - 6] = f0.w
            let rs1 = start + 8 * (groups + group), fs1 = start + size - 1 - 8 * (groups + group)
            output[rs1] = r1.x; output[fs1] = f1.x
            output[rs1 + 2] = r1.y; output[fs1 - 2] = f1.y
            output[rs1 + 4] = r1.z; output[fs1 - 4] = f1.z
            output[rs1 + 6] = r1.w; output[fs1 - 6] = f1.w
        }
    }

    private mutating func turn() {
        let half = points.count / 2
        let roots = tables.roots
        let secondStage = tables.secondStageRoots
        let scalarRoots = tables.scalarRoots
        precondition(points.count == 2 * half && spare.count == 2 * half && roots.count >= half && secondStage.count >= half && scalarRoots.count >= half)
        for group in 0 ..< half {
            let first = points[group], second = points[half + group]
            let sum = first + second, turned = (first - second) * roots[group]
            let (low, high) = Self.woven(sum.real, turned.real), (lower, higher) = Self.woven(sum.imaginary, turned.imaginary)
            spare[2 * group] = CosinePoints(real: low, imaginary: lower)
            spare[2 * group + 1] = CosinePoints(real: high, imaginary: higher)
        }
        swap(&points, &spare)
        for group in 0 ..< half {
            let first = points[group], second = points[half + group]
            let sum = first + second, turned = (first - second) * secondStage[group]
            spare[2 * group] = CosinePoints(real: SIMD4(lowHalf: sum.real.lowHalf, highHalf: turned.real.lowHalf),
                                            imaginary: SIMD4(lowHalf: sum.imaginary.lowHalf, highHalf: turned.imaginary.lowHalf))
            spare[2 * group + 1] = CosinePoints(real: SIMD4(lowHalf: sum.real.highHalf, highHalf: turned.real.highHalf),
                                                imaginary: SIMD4(lowHalf: sum.imaginary.highHalf, highHalf: turned.imaginary.highHalf))
        }
        swap(&points, &spare)
        for group in 0 ..< half {
            let first = points[group], second = points[half + group]
            spare[2 * group] = first + second
            spare[2 * group + 1] = (first - second) * scalarRoots[group]
        }
        swap(&points, &spare)
        var stride = 2
        while stride < half {
            var blockStart = 0
            while blockStart + stride <= half {
                let corner = scalarRoots[blockStart]
                let destLow = 2 * blockStart, destHigh = destLow + stride
                precondition(destHigh + stride <= spare.count)
                for offset in 0 ..< stride {
                    let group = blockStart + offset
                    let first = points[group], second = points[half + group]
                    spare[destLow + offset] = first + second
                    spare[destHigh + offset] = (first - second) * corner
                }
                blockStart += stride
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

import Foundation

enum KaiserWindow {
    static func weight(_ position: Double, shape: Double, includeBoundary: Bool = true) -> Double {
        let square = shape * shape * (1 - position * position)
        guard includeBoundary ? square >= 0 : square > 0 else { return 0 }
        var (term, sum) = (1.0, 1.0)
        for index in 1 ... 32 {
            term *= square / Double(4 * index * index)
            sum += term
        }
        return sum
    }

    static func sincTaps(taps: Range<Int>, phases: Int, cutoff: Double, reach: Double, shape: Double, includeBoundary: Bool = true) -> [Float] {
        (0 ... phases).flatMap { phase -> [Float] in
            let shift = Double(phase) / Double(phases)
            let row = taps.map { index -> Double in
                let distance = Double(index) - shift
                let window = weight(distance / reach, shape: shape, includeBoundary: includeBoundary)
                guard window > 0 else { return 0 }
                let angle = Double.pi * distance * cutoff
                return (angle == 0 ? 1 : sin(angle) / angle) * window
            }
            let sum = row.reduce(0, +)
            return row.map { Float($0 / sum) }
        }
    }
}

package struct AudioResampler {
    private static let crossings = 32.0
    private static let cutoff = 0.95
    private static let shape = 9.0
    private static let maximumPhases = 1024

    private let (inputRate, outputRate): (Int, Int)
    private let reach: Int
    private let phases: Int
    private let weights: [Float]
    private var history: [SIMD2<Float>]
    private var position: (whole: Int, part: Int)
    private var (received, produced) = (0, 0)

    package init(from inputRate: Int, to outputRate: Int) {
        (self.inputRate, self.outputRate) = (inputRate, outputRate)
        let scale = min(1, Double(outputRate) / Double(inputRate)) * Self.cutoff
        reach = inputRate == outputRate ? 0 : 2 * Int((Self.crossings / scale / 2).rounded(.up))
        phases = min(outputRate / Self.greatestCommonDivisor(inputRate, outputRate), max(1, Int(Double(Self.maximumPhases) * scale)))
        weights = Self.weights(scale: scale, reach: reach, phases: phases)
        history = [SIMD2<Float>](repeating: .zero, count: reach)
        position = (reach, 0)
    }

    package mutating func write(_ frames: [SIMD2<Float>], into output: inout [SIMD2<Float>]) {
        received += frames.count
        guard inputRate != outputRate else { return output += frames }
        history += frames
        produce(limit: .max, into: &output)
    }

    mutating func finish(into output: inout [SIMD2<Float>]) {
        guard inputRate != outputRate else { return }
        history += repeatElement(.zero, count: 2 * reach + 1)
        let (whole, part) = received.quotientAndRemainder(dividingBy: inputRate)
        produce(limit: whole * outputRate + (2 * part * outputRate + inputRate) / (2 * inputRate), into: &output)
    }

    private mutating func produce(limit: Int, into output: inout [SIMD2<Float>]) {
        while produced < limit, position.whole + reach < history.count {
            output.append(value(at: position.whole, part: position.part))
            produced += 1
            position.part += inputRate
            position.whole += position.part / outputRate
            position.part %= outputRate
        }
        let used = min(position.whole - reach, history.count)
        history.removeFirst(used)
        position.whole -= used
    }

    private func value(at center: Int, part: Int) -> SIMD2<Float> {
        let (phase, rest) = (part * phases).quotientAndRemainder(dividingBy: outputRate)
        let first = center - reach, near = filtered(first, phase: phase)
        guard rest > 0 else { return near }
        return near + (filtered(first, phase: phase + 1) - near) * (Float(rest) / Float(outputRate))
    }

    private func filtered(_ first: Int, phase: Int) -> SIMD2<Float> {
        let row = phase * 2 * reach
        var sums = (SIMD2<Float>.zero, SIMD2<Float>.zero, SIMD2<Float>.zero, SIMD2<Float>.zero)
        for tap in stride(from: 0, to: 2 * reach, by: 4) {
            sums.0 += history[first + tap] * weights[row + tap]
            sums.1 += history[first + tap + 1] * weights[row + tap + 1]
            sums.2 += history[first + tap + 2] * weights[row + tap + 2]
            sums.3 += history[first + tap + 3] * weights[row + tap + 3]
        }
        return sums.0 + sums.1 + (sums.2 + sums.3)
    }

    private static func weights(scale: Double, reach: Int, phases: Int) -> [Float] {
        guard reach > 0 else { return [] }
        return KaiserWindow.sincTaps(taps: -reach ..< reach, phases: phases, cutoff: scale, reach: Double(reach), shape: shape)
    }

    private static func greatestCommonDivisor(_ first: Int, _ second: Int) -> Int {
        var (larger, smaller) = (first, second)
        while smaller > 0 { (larger, smaller) = (smaller, larger % smaller) }
        return larger
    }
}

import Foundation

enum KaiserWindow {
    static func weight(_ position: Double, shape: Double) -> Double {
        let square = shape * shape * (1 - position * position)
        guard square >= 0 else { return 0 }
        var (term, sum) = (1.0, 1.0)
        for index in 1 ... 32 {
            term *= square / Double(4 * index * index)
            sum += term
        }
        return sum
    }
}

private final class ResamplerTable {
    let reach: Int
    let phases: Int
    let weights: ContiguousArray<SIMD4<Float>>

    init(reach: Int, phases: Int, weights: ContiguousArray<SIMD4<Float>>) {
        self.reach = reach
        self.phases = phases
        self.weights = weights
    }
}

private struct ResamplerRatePair: Hashable {
    let inputRate: Int
    let outputRate: Int
}

struct AudioResampler {
    private static let crossings = 32.0
    private static let cutoff = 0.95
    private static let shape = 9.0
    private static let maximumPhases = 1024
    private static let tableLock = NSLock()
    private static var tableCache: [ResamplerRatePair: ResamplerTable] = [:]

    private let (inputRate, outputRate): (Int, Int)
    private let reach: Int
    private let phases: Int
    private let weights: ContiguousArray<SIMD4<Float>>
    private var history: ContiguousArray<SIMD2<Float>>
    private var historyStart = 0
    private var position: (whole: Int, part: Int)
    private var (received, produced) = (0, 0)

    init(from inputRate: Int, to outputRate: Int) {
        (self.inputRate, self.outputRate) = (inputRate, outputRate)
        if inputRate == outputRate {
            reach = 0
            phases = 1
            weights = []
        } else {
            let table = Self.cachedTable(from: inputRate, to: outputRate)
            reach = table.reach
            phases = table.phases
            weights = table.weights
        }
        history = ContiguousArray<SIMD2<Float>>(repeating: .zero, count: reach)
        position = (reach, 0)
    }

    private static func cachedTable(from inputRate: Int, to outputRate: Int) -> ResamplerTable {
        let key = ResamplerRatePair(inputRate: inputRate, outputRate: outputRate)
        tableLock.lock()
        if let cached = tableCache[key] {
            tableLock.unlock()
            return cached
        }
        tableLock.unlock()
        let scale = min(1, Double(outputRate) / Double(inputRate)) * Self.cutoff
        let reach = 2 * Int((Self.crossings / scale / 2).rounded(.up))
        let phases = min(outputRate / Self.greatestCommonDivisor(inputRate, outputRate), max(1, Int(Double(Self.maximumPhases) * scale)))
        let table = ResamplerTable(reach: reach, phases: phases, weights: Self.weights(scale: scale, reach: reach, phases: phases))
        tableLock.lock()
        tableCache[key] = table
        tableLock.unlock()
        return table
    }

    mutating func write(_ frames: [SIMD2<Float>], into output: inout [SIMD2<Float>]) {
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
        let available = history.count - historyStart
        if available > position.whole + reach {
            let estimated = min(limit - produced, ((available - reach - position.whole) * outputRate + inputRate - 1) / inputRate)
            if estimated > 0 { output.reserveCapacity(output.count + estimated) }
        }
        let span = 2 * reach
        let pairSpan = reach
        while produced < limit, historyStart + position.whole + reach < history.count {
            let (phase, rest) = (position.part * phases).quotientAndRemainder(dividingBy: outputRate)
            let first = historyStart + position.whole - reach
            if rest == 0 {
                output.append(Self.filtered(history: history, weights: weights, first: first, row: phase * pairSpan, span: span))
            } else {
                output.append(Self.filteredPair(history: history, weights: weights, first: first, row0: phase * pairSpan, row1: (phase + 1) * pairSpan, span: span, rest: rest, outputRate: outputRate))
            }
            produced += 1
            position.part += inputRate
            if position.part >= outputRate {
                position.whole += position.part / outputRate
                position.part %= outputRate
            }
        }
        let used = min(position.whole - reach, history.count - historyStart)
        if used > 0 {
            historyStart += used
            position.whole -= used
            if historyStart >= max(1024, history.count / 2) {
                history.removeFirst(historyStart)
                historyStart = 0
            }
        }
    }

    @inline(__always)
    private static func filtered(history: borrowing ContiguousArray<SIMD2<Float>>, weights: borrowing ContiguousArray<SIMD4<Float>>, first: Int, row: Int, span: Int) -> SIMD2<Float> {
        let halfPairs = span >> 2
        precondition(first >= 0 && first + 4 * halfPairs <= history.count && row >= 0 && row + 2 * halfPairs <= weights.count)
        var s0 = SIMD4<Float>.zero, s1 = SIMD4<Float>.zero
        var s2 = SIMD4<Float>.zero, s3 = SIMD4<Float>.zero
        let quads = halfPairs >> 1
        for i in 0 ..< quads {
            let h = first + 8 * i
            let w = row + 4 * i
            s0 += SIMD4(lowHalf: history[h], highHalf: history[h + 1]) * weights[w]
            s1 += SIMD4(lowHalf: history[h + 2], highHalf: history[h + 3]) * weights[w + 1]
            s2 += SIMD4(lowHalf: history[h + 4], highHalf: history[h + 5]) * weights[w + 2]
            s3 += SIMD4(lowHalf: history[h + 6], highHalf: history[h + 7]) * weights[w + 3]
        }
        if (halfPairs & 1) != 0 {
            let h = first + 8 * quads
            let w = row + 4 * quads
            s0 += SIMD4(lowHalf: history[h], highHalf: history[h + 1]) * weights[w]
            s1 += SIMD4(lowHalf: history[h + 2], highHalf: history[h + 3]) * weights[w + 1]
        }
        let sum = (s0 + s2) + (s1 + s3)
        return sum.lowHalf + sum.highHalf
    }

    @inline(__always)
    private static func filteredPair(history: borrowing ContiguousArray<SIMD2<Float>>, weights: borrowing ContiguousArray<SIMD4<Float>>, first: Int, row0: Int, row1: Int, span: Int, rest: Int, outputRate: Int) -> SIMD2<Float> {
        let halfPairs = span >> 2
        precondition(first >= 0 && first + 4 * halfPairs <= history.count && row0 >= 0 && row1 + 2 * halfPairs <= weights.count)
        var a0 = SIMD4<Float>.zero, a1 = SIMD4<Float>.zero
        var b0 = SIMD4<Float>.zero, b1 = SIMD4<Float>.zero
        for i in 0 ..< halfPairs {
            let h = first + 4 * i
            let w0 = row0 + 2 * i
            let w1 = row1 + 2 * i
            let p0 = SIMD4(lowHalf: history[h], highHalf: history[h + 1])
            let p1 = SIMD4(lowHalf: history[h + 2], highHalf: history[h + 3])
            a0 += p0 * weights[w0]
            b0 += p0 * weights[w1]
            a1 += p1 * weights[w0 + 1]
            b1 += p1 * weights[w1 + 1]
        }
        let near = (a0.lowHalf + a0.highHalf) + (a1.lowHalf + a1.highHalf)
        let far = (b0.lowHalf + b0.highHalf) + (b1.lowHalf + b1.highHalf)
        return near + (far - near) * (Float(rest) / Float(outputRate))
    }

    private static func weights(scale: Double, reach: Int, phases: Int) -> ContiguousArray<SIMD4<Float>> {
        guard reach > 0 else { return [] }
        var packed = ContiguousArray<SIMD4<Float>>()
        packed.reserveCapacity((phases + 1) * reach)
        for phase in 0 ... phases {
            let row = (0 ..< 2 * reach).map { tap -> Double in
                let distance = Double(tap - reach) - Double(phase) / Double(phases)
                let angle = Double.pi * distance * scale
                return (angle == 0 ? 1 : sin(angle) / angle) * KaiserWindow.weight(distance / Double(reach), shape: shape)
            }
            let sum = row.reduce(0, +)
            var tap = 0
            while tap < 2 * reach {
                let w0 = Float(row[tap] / sum), w1 = Float(row[tap + 1] / sum)
                packed.append(SIMD4(w0, w0, w1, w1))
                tap += 2
            }
        }
        return packed
    }

    private static func greatestCommonDivisor(_ first: Int, _ second: Int) -> Int {
        var (larger, smaller) = (first, second)
        while smaller > 0 { (larger, smaller) = (smaller, larger % smaller) }
        return larger
    }
}

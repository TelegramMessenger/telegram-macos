import Foundation

public struct AudioFeatureFrame: Equatable {
    public var time: Double
    public var bassDB: Float
    public var levelDB: Float
    public var flux: Float

    public init(time: Double, bassDB: Float, levelDB: Float, flux: Float) {
        (self.time, self.bassDB, self.levelDB, self.flux) = (time, bassDB, levelDB, flux)
    }
}

public final class AudioFeatureExtractor {
    public static let frameLength = 2048
    public static let hop = 512
    private static let half = frameLength / 2
    private static let window: [Float] = (0 ..< frameLength).map { Float((2.0 / 3).squareRoot() * (1 - cos(2 * .pi * Double($0) / Double(frameLength)))) }

    public let sampleRate: Double
    public var framesPerSecond: Double { sampleRate / Double(Self.hop) }
    private let bassBins: ClosedRange<Int>
    private let topBin: Int
    private var spectrum = AudioSpectrum(half: half)
    private var previous = [Float](repeating: 0, count: half)
    private var pending: [Float] = []
    private var consumed = 0
    private var pendingStartTime = 0.0

    public var bufferedSampleCount: Int { pending.count }
    public var nextSampleTime: Double { pendingStartTime + Double(pending.count) / sampleRate }

    public init?(sampleRate: Double) {
        guard sampleRate > 0 else { return nil }
        self.sampleRate = sampleRate
        let binHz = sampleRate / Double(Self.frameLength)
        bassBins = max(Int(30 / binHz), 1) ... max(Int(160 / binHz), 2)
        topBin = min(Int(9000 / binHz), Self.half - 1)
    }

    public func reset(at time: Double) {
        pending.removeAll(keepingCapacity: true)
        consumed = 0
        pendingStartTime = time
        previous = [Float](repeating: 0, count: Self.half)
    }

    public func append<Samples: RandomAccessCollection>(int16 samples: Samples, channels: Int) -> [AudioFeatureFrame] where Samples.Element == Int16 {
        guard channels > 0 else { return [] }
        let scale = 1 / (32768 * Float(channels))
        var sum: Float = 0, channel = 0
        for sample in Array(samples) {
            sum += Float(sample)
            channel += 1
            if channel == channels {
                pending.append(sum * scale)
                (sum, channel) = (0, 0)
            }
        }
        return takeFrames()
    }

    public func append<Samples: Collection>(_ samples: Samples) -> [AudioFeatureFrame] where Samples.Element == Float {
        pending.append(contentsOf: samples)
        return takeFrames()
    }

    private func takeFrames() -> [AudioFeatureFrame] {
        var frames: [AudioFeatureFrame] = []
        while consumed + Self.frameLength <= pending.count {
            frames.append(frame(at: pendingStartTime + Double(consumed) / sampleRate))
            consumed += Self.hop
        }
        if consumed >= 65536 {
            pending.removeFirst(consumed)
            pendingStartTime += Double(consumed) / sampleRate
            consumed = 0
        }
        return frames
    }

    private func frame(at time: Double) -> AudioFeatureFrame {
        spectrum.transform(pending, from: consumed, window: Self.window)
        var low: Float = 0, all: Float = 0, rise: Float = 0
        var powers = SIMD8<Float>()
        for bin in 0 ... topBin {
            let lane = bin % 8
            if lane == 0 { powers = spectrum.powers(bin / 8) }
            if bin == 0 { continue }
            let power = powers[AudioSpectrum.lanes[lane]]
            all += power
            if bassBins.contains(bin) { low += power }
            let level = log1p(power.squareRoot())
            rise += max(0, level - previous[bin])
            previous[bin] = level
        }
        return AudioFeatureFrame(time: time, bassDB: 10 * log10(low + 1e-6), levelDB: 10 * log10(all + 1e-6), flux: rise)
    }
}

private struct AudioSpectrum {
    private struct Row {
        var x = SIMD8<Float>(), y = SIMD8<Float>()

        @inline(__always) func turned(_ turn: Row) -> Row { Row(x: x * turn.x - y * turn.y, y: x * turn.y + y * turn.x) }
        static func + (a: Row, b: Row) -> Row { Row(x: a.x + b.x, y: a.y + b.y) }
        static func - (a: Row, b: Row) -> Row { Row(x: a.x - b.x, y: a.y - b.y) }
    }

    static let lanes = [0, 4, 2, 6, 1, 5, 3, 7]
    private let half: Int
    private let steps: [Row]
    private var rows: [Row]
    private var next: [Row]

    init(half: Int) {
        self.half = half
        let turns = (0 ..< half).map { index -> SIMD2<Float> in
            let angle = .pi * Double(index) / Double(half)
            return SIMD2(Float(cos(angle)), Float(-sin(angle)))
        }
        var steps = [Row]()
        var size = 1
        while size <= half {
            for row in 0 ..< max(size / 8, 1) {
                var step = Row()
                for lane in 0 ..< 8 {
                    let index = row * 8 + Self.lanes[lane] * min(size, 8) / 8
                    let turn = turns[index * (half / size)]
                    (step.x[lane], step.y[lane]) = (turn.x, turn.y)
                }
                steps.append(step)
            }
            size *= 2
        }
        self.steps = steps
        rows = [Row](repeating: Row(), count: half / 8)
        next = rows
    }

    mutating func transform(_ samples: [Float], from start: Int, window: [Float]) {
        for row in 0 ..< half / 8 {
            var x = SIMD8<Float>(), y = SIMD8<Float>()
            for lane in 0 ..< 8 {
                let index = row * 16 + lane * 2
                x[lane] = samples[start + index] * window[index]
                y[lane] = samples[start + index + 1] * window[index + 1]
            }
            rows[row] = Row(x: x, y: y)
        }
        let middle = half / 16
        var size = 1, base = 0
        while size < 8 {
            for index in 0 ..< middle {
                let first = rows[index], second = rows[index + middle].turned(steps[base])
                let sum = first + second, difference = first - second
                var low = Row(), high = Row()
                (low.x.evenHalf, low.x.oddHalf) = (sum.x.lowHalf, difference.x.lowHalf)
                (low.y.evenHalf, low.y.oddHalf) = (sum.y.lowHalf, difference.y.lowHalf)
                (high.x.evenHalf, high.x.oddHalf) = (sum.x.highHalf, difference.x.highHalf)
                (high.y.evenHalf, high.y.oddHalf) = (sum.y.highHalf, difference.y.highHalf)
                (next[index * 2], next[index * 2 + 1]) = (low, high)
            }
            swap(&rows, &next)
            (size, base) = (size * 2, base + 1)
        }
        while size < half {
            let width = size / 8
            for block in stride(from: 0, to: middle, by: width) {
                for index in 0 ..< width {
                    let first = rows[block + index], second = rows[block + index + middle].turned(steps[base + index])
                    next[block * 2 + index] = first + second
                    next[block * 2 + index + width] = first - second
                }
            }
            swap(&rows, &next)
            (size, base) = (size * 2, base + width)
        }
    }

    private func mirrored(_ index: Int) -> Row {
        let edge = rows[(half / 8 - index) % rows.count], row = rows[half / 8 - 1 - index]
        return Row(
            x: SIMD8(edge.x[0], row.x[1], row.x[3], row.x[2], row.x[7], row.x[6], row.x[5], row.x[4]),
            y: -SIMD8(edge.y[0], row.y[1], row.y[3], row.y[2], row.y[7], row.y[6], row.y[5], row.y[4])
        )
    }

    func powers(_ index: Int) -> SIMD8<Float> {
        let row = rows[index], other = mirrored(index), turn = steps[steps.count - half / 8 + index]
        let even = row + other, odd = (row - other).turned(turn)
        let x = even.x + odd.y, y = even.y - odd.x
        return x * x + y * y
    }
}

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
        pending.reserveCapacity(pending.count + samples.count / channels)
        for sample in samples {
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
        for bin in 1 ... topBin {
            let power = spectrum.power(bin)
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
    private let half: Int
    private let order: [Int]
    private let turns: [SIMD2<Float>]
    private var values: [SIMD2<Float>]

    init(half: Int) {
        self.half = half
        let bits = half.trailingZeroBitCount
        order = (0 ..< half).map { index in (0 ..< bits).reduce(0) { $0 | (index >> $1 & 1) << (bits - 1 - $1) } }
        turns = (0 ..< half).map { SIMD2(Float(cos(.pi * Double($0) / Double(half))), Float(-sin(.pi * Double($0) / Double(half)))) }
        values = [SIMD2<Float>](repeating: .zero, count: half)
    }

    private static func product(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> SIMD2<Float> { SIMD2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x) }

    mutating func transform(_ samples: [Float], from start: Int, window: [Float]) {
        for index in 0 ..< half {
            values[order[index]] = SIMD2(samples[start + index * 2] * window[index * 2], samples[start + index * 2 + 1] * window[index * 2 + 1])
        }
        var size = 1
        while size < half {
            let step = half / size
            for block in stride(from: 0, to: half, by: size * 2) {
                for index in 0 ..< size {
                    let first = values[block + index], second = Self.product(values[block + index + size], turns[index * step])
                    values[block + index] = first + second
                    values[block + index + size] = first - second
                }
            }
            size *= 2
        }
    }

    func power(_ bin: Int) -> Float {
        let value = values[bin], mirror = values[half - bin] * SIMD2(1, -1)
        let even = value + mirror, odd = Self.product(value - mirror, turns[bin])
        let result = SIMD2(even.x + odd.y, even.y - odd.x)
        return (result * result).sum()
    }
}

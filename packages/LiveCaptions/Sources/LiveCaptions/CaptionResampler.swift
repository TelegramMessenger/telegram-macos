import Foundation

public struct CaptionResampler {
    public static let outputRate = 16_000

    public let inputRate: Int
    private let factor: Int
    private let halfFilter: [SIMD4<Float>]
    private let centerWeight: Float
    private var tapCount: Int { halfFilter.count * 8 + 1 }
    private var pending: [Float] = []
    private var phase = 0

    public init?(inputRate: Int) {
        guard inputRate >= 8_000, inputRate <= 192_000 else {
            return nil
        }
        self.inputRate = inputRate
        self.factor = inputRate % Self.outputRate == 0 ? inputRate / Self.outputRate : 0
        if inputRate <= CaptionResampler.outputRate {
            self.halfFilter = []
            self.centerWeight = 1
        } else {
            let radius = 8 * ((inputRate + Self.outputRate - 1) / Self.outputRate)
            let filter = CaptionResampler.lowPass(cutoff: 7_200 / Double(inputRate), taps: 2 * radius + 1)
            self.centerWeight = filter[radius]
            self.halfFilter = stride(from: 0, to: radius, by: 4).map { i in
                SIMD4(filter[i], filter[i + 1], filter[i + 2], filter[i + 3])
            }
        }
    }

    private static func lowPass(cutoff: Double, taps: Int) -> [Float] {
        let middle = Double(taps - 1) / 2
        var result = [Float](repeating: 0, count: taps)
        var sum: Double = 0
        for index in 0 ..< taps {
            let x = Double(index) - middle
            let sinc = x == 0 ? 2 * cutoff : sin(2 * Double.pi * cutoff * x) / (Double.pi * x)
            let window = 0.42 - 0.5 * cos(2 * Double.pi * Double(index) / Double(taps - 1)) + 0.08 * cos(4 * Double.pi * Double(index) / Double(taps - 1))
            let value = sinc * window
            result[index] = Float(value)
            sum += value
        }
        for index in 0 ..< taps {
            result[index] = Float(Double(result[index]) / sum)
        }
        return result
    }

    public static func floats(fromInt16 data: Data) -> [Float] {
        let count = data.count / MemoryLayout<Int16>.size
        guard count > 0 else {
            return []
        }
        let bytes = [UInt8](data)
        precondition(bytes.count >= count * 2)
        var output = [Float](repeating: 0, count: count)
        let scale = Float(1) / Float(32_768)
        var byteIndex = 0
        for index in output.indices {
            let sample = Int16(bitPattern: UInt16(bytes[byteIndex]) | UInt16(bytes[byteIndex + 1]) << 8)
            output[index] = Float(sample) * scale
            byteIndex += 2
        }
        return output
    }

    public mutating func process(int16 data: Data) -> [Float] {
        return self.process(CaptionResampler.floats(fromInt16: data))
    }

    public mutating func process(_ samples: [Float]) -> [Float] {
        guard !samples.isEmpty else {
            return []
        }
        if self.factor == 1 {
            return samples
        }
        self.pending.append(contentsOf: samples)
        let taps = self.tapCount
        if self.factor > 1 {
            guard self.pending.count >= taps else {
                return []
            }
            let count = (self.pending.count - taps) / self.factor + 1
            var output = [Float](repeating: 0, count: count)
            for index in output.indices {
                output[index] = filtered(at: index * self.factor)
            }
            self.pending.removeFirst(count * self.factor)
            return output
        }
        var output: [Float] = []
        output.reserveCapacity(samples.count * Self.outputRate / self.inputRate + 2)
        var base = 0
        while base + taps < self.pending.count {
            let first = filtered(at: base)
            let second = filtered(at: base + 1)
            let fraction = Float(self.phase) / Float(Self.outputRate)
            output.append(first + (second - first) * fraction)
            self.phase += self.inputRate
            base += self.phase / Self.outputRate
            self.phase %= Self.outputRate
        }
        self.pending.removeFirst(base)
        return output
    }

    private func filtered(at start: Int) -> Float {
        if halfFilter.isEmpty { return pending[start] }
        var front = start
        var back = start + tapCount - 1
        var lanes = SIMD4<Float>.zero
        for weight in halfFilter {
            let left = SIMD4(pending[front], pending[front + 1], pending[front + 2], pending[front + 3])
            let right = SIMD4(pending[back], pending[back - 1], pending[back - 2], pending[back - 3])
            lanes += (left + right) * weight
            front += 4
            back -= 4
        }
        return lanes.sum() + pending[front] * centerWeight
    }

    public static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else {
            return 0
        }
        let energy = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
        return Float((energy / Double(samples.count)).squareRoot())
    }

    public struct Recording {
        private var resampler: CaptionResampler?

        public init() {}

        public mutating func append(int16 data: Data, sampleCount: Int, channels: Int, sampleRate: Int) -> [Float]? {
            let count = data.count / MemoryLayout<Int16>.size
            guard sampleCount > 0, UInt32(exactly: sampleCount) != nil, channels > 0,
                  data.count.isMultiple(of: MemoryLayout<Int16>.size), count.isMultiple(of: channels),
                  count / channels == sampleCount else { return nil }
            if resampler == nil {
                guard var first = CaptionResampler(inputRate: sampleRate) else { return nil }
                first.pending = Array(repeating: 0, count: first.tapCount / 2)
                resampler = first
            }
            guard resampler?.inputRate == sampleRate else { return nil }
            let samples = CaptionResampler.floats(fromInt16: data)
            if channels == 1 { return resampler?.process(samples) }
            let mono = stride(from: 0, to: count, by: channels).map { start in
                samples[start ..< start + channels].reduce(0, +) / Float(channels)
            }
            return resampler?.process(mono)
        }

        public mutating func finish() -> [Float] {
            guard var resampler else { return [] }
            self.resampler = nil
            let padding = resampler.tapCount / 2 + (resampler.factor == 0 ? 1 : 0)
            return resampler.process(Array(repeating: 0, count: padding))
        }
    }
}

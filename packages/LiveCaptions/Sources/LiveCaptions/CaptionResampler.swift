#if canImport(Accelerate)
import Accelerate
#endif
import Foundation

public struct CaptionResampler {
    public static let outputRate = 16_000

    public let inputRate: Int
    private let factor: Int
    private let step: Double
    private let filter: [Float]
    private var pending: [Float] = []
    private var position: Double = 0

    public init?(inputRate: Int) {
        guard inputRate >= 8_000, inputRate <= 192_000 else {
            return nil
        }
        self.inputRate = inputRate
        if inputRate % CaptionResampler.outputRate == 0 {
            self.factor = inputRate / CaptionResampler.outputRate
            self.step = Double(self.factor)
        } else {
            self.factor = 0
            self.step = Double(inputRate) / Double(CaptionResampler.outputRate)
        }
        if inputRate <= CaptionResampler.outputRate {
            self.filter = [1]
        } else {
            self.filter = CaptionResampler.lowPass(cutoff: 7_200 / Double(inputRate), taps: 16 * Int(self.step.rounded(.up)) + 1)
        }
    }

    static func lowPass(cutoff: Double, taps: Int) -> [Float] {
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
        let taps = self.filter.count
        if self.factor > 1 {
            guard self.pending.count >= taps else {
                return []
            }
            let count = (self.pending.count - taps) / self.factor + 1
            var output = [Float](repeating: 0, count: count)
            #if canImport(Accelerate)
            vDSP_desamp(self.pending, vDSP_Stride(self.factor), self.filter, &output, vDSP_Length(count), vDSP_Length(taps))
            #else
            for index in output.indices {
                output[index] = Self.scalarDot(self.pending, from: index * self.factor, self.filter)
            }
            #endif
            self.pending.removeFirst(count * self.factor)
            return output
        }
        var output: [Float] = []
        output.reserveCapacity(Int(Double(samples.count) / self.step) + 2)
        var window: [Float] = []
        while true {
            let base = Int(self.position)
            guard base + taps + 1 <= self.pending.count else {
                break
            }
            let first = CaptionResampler.dot(self.pending, from: base, self.filter, window: &window)
            let second = CaptionResampler.dot(self.pending, from: base + 1, self.filter, window: &window)
            let fraction = Float(self.position - Double(base))
            output.append(first + (second - first) * fraction)
            self.position += self.step
        }
        let consumed = min(Int(self.position), self.pending.count)
        self.pending.removeFirst(consumed)
        self.position -= Double(consumed)
        return output
    }

    static func dot(_ signal: [Float], from start: Int, _ filter: [Float], window: inout [Float]) -> Float {
        precondition(start >= 0 && start + filter.count <= signal.count)
        #if canImport(Accelerate)
        if #available(macOS 10.15, *) {
            return vDSP.dot(signal[start ..< start + filter.count], filter)
        }
        return CaptionResampler.dotThroughWindow(signal, from: start, filter, window: &window)
        #else
        return scalarDot(signal, from: start, filter)
        #endif
    }

    #if canImport(Accelerate)
    static func dotThroughWindow(_ signal: [Float], from start: Int, _ filter: [Float], window: inout [Float]) -> Float {
        precondition(start >= 0 && start + filter.count <= signal.count)
        if window.count != filter.count {
            window = [Float](repeating: 0, count: filter.count)
        }
        window.replaceSubrange(0 ..< filter.count, with: signal[start ..< start + filter.count])
        var result: Float = 0
        vDSP_dotpr(window, 1, filter, 1, &result, vDSP_Length(filter.count))
        return result
    }
    #else
    private static func scalarDot(_ signal: [Float], from start: Int, _ filter: [Float]) -> Float {
        var result: Float = 0
        for index in filter.indices {
            result += signal[start + index] * filter[index]
        }
        return result
    }
    #endif

    public static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else {
            return 0
        }
        #if canImport(Accelerate)
        var result: Float = 0
        vDSP_rmsqv(samples, 1, &result, vDSP_Length(samples.count))
        return result
        #else
        return (scalarDot(samples, from: 0, samples) / Float(samples.count)).squareRoot()
        #endif
    }
}

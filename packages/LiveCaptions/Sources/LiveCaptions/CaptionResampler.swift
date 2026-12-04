import Accelerate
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
        var output = [Float](repeating: 0, count: count)
        data.withUnsafeBytes { raw in
            guard let source = raw.bindMemory(to: Int16.self).baseAddress else {
                return
            }
            output.withUnsafeMutableBufferPointer { destination in
                vDSP_vflt16(source, 1, destination.baseAddress!, 1, vDSP_Length(count))
                var scale = Float(1) / Float(32_768)
                vDSP_vsmul(destination.baseAddress!, 1, &scale, destination.baseAddress!, 1, vDSP_Length(count))
            }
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
            self.pending.withUnsafeBufferPointer { input in
                self.filter.withUnsafeBufferPointer { filter in
                    output.withUnsafeMutableBufferPointer { destination in
                        vDSP_desamp(input.baseAddress!, vDSP_Stride(self.factor), filter.baseAddress!, destination.baseAddress!, vDSP_Length(count), vDSP_Length(taps))
                    }
                }
            }
            self.pending.removeFirst(count * self.factor)
            return output
        }
        var output: [Float] = []
        output.reserveCapacity(Int(Double(samples.count) / self.step) + 2)
        self.pending.withUnsafeBufferPointer { input in
            self.filter.withUnsafeBufferPointer { filter in
                while true {
                    let base = Int(self.position)
                    guard base + taps + 1 <= input.count else {
                        break
                    }
                    var first: Float = 0
                    var second: Float = 0
                    vDSP_dotpr(input.baseAddress! + base, 1, filter.baseAddress!, 1, &first, vDSP_Length(taps))
                    vDSP_dotpr(input.baseAddress! + base + 1, 1, filter.baseAddress!, 1, &second, vDSP_Length(taps))
                    let fraction = Float(self.position - Double(base))
                    output.append(first + (second - first) * fraction)
                    self.position += self.step
                }
            }
        }
        let consumed = min(Int(self.position), self.pending.count)
        self.pending.removeFirst(consumed)
        self.position -= Double(consumed)
        return output
    }

    public static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else {
            return 0
        }
        var result: Float = 0
        vDSP_rmsqv(samples, 1, &result, vDSP_Length(samples.count))
        return result
    }
}

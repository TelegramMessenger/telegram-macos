import IdentifiedEquatable
import Foundation

public final class AudioWaveform: ValueEquatable {
    public let samples: Data
    public let peak: Int32

    public init(samples: Data, peak: Int32) {
        self.samples = samples
        self.peak = peak
    }

    public convenience init(bitstream: Data, bitsPerSample: Int) {
        guard bitsPerSample == 5, bitstream.count <= 1024 * 1024 else {
            self.init(samples: Data(), peak: 31)
            return
        }
        let numSamples = bitstream.count * 8 / 5
        var result = [UInt8](repeating: 0, count: numSamples * 2)
        for index in 0 ..< numSamples {
            let bitOffset = index * 5
            let byteOffset = bitOffset / 8
            let shift = bitOffset % 8
            var value = UInt16(bitstream[bitstream.startIndex + byteOffset]) >> shift
            if shift > 3 {
                value |= UInt16(bitstream[bitstream.startIndex + byteOffset + 1]) << (8 - shift)
            }
            result[index * 2] = UInt8(value & 31)
        }
        self.init(samples: Data(result), peak: 31)
    }

    private func sample(at index: Int) -> UInt16 {
        let offset = self.samples.startIndex + index * 2
        return UInt16(self.samples[offset]) | UInt16(self.samples[offset + 1]) << 8
    }

    public func makeBitstream() -> Data {
        let numSamples = self.samples.count / 2
        guard numSamples <= 1024 * 1024 * 8 / 5 else {
            return Data()
        }
        let bitstreamLength = (numSamples * 5 + 7) / 8
        var result = [UInt8](repeating: 0, count: bitstreamLength)
        guard self.peak > 0 else {
            return Data(result)
        }
        for index in 0 ..< numSamples {
            let amplitude = abs(Int32(Int16(bitPattern: self.sample(at: index))))
            let value = UInt16(min(31, amplitude * 31 / self.peak))
            let bitOffset = index * 5
            let byteOffset = bitOffset / 8
            let shift = bitOffset % 8
            result[byteOffset] |= UInt8(truncatingIfNeeded: value << shift)
            if shift > 3 {
                result[byteOffset + 1] |= UInt8(value >> (8 - shift))
            }
        }
        return Data(result)
    }

    public func peaks(count: Int) -> [CGFloat] {
        let sourceCount = self.samples.count / 2
        guard count > 0, count <= 65536, sourceCount > 0 else {
            return []
        }
        var result = [CGFloat](repeating: 0, count: count)
        var maxSample: UInt16 = 0
        for index in 0 ..< sourceCount {
            maxSample = max(maxSample, self.sample(at: index))
        }
        let invScale = 1.0 / max(1.0, CGFloat(maxSample))
        let quotient = sourceCount / count
        let remainder = sourceCount % count
        for index in 0 ..< count {
            let start = index * quotient + index * remainder / count
            let next = (index + 1) * quotient + (index + 1) * remainder / count
            let end = min(sourceCount, max(start + 1, next))
            var peak: UInt16 = 0
            for sampleIndex in start ..< end {
                peak = max(peak, self.sample(at: sampleIndex))
            }
            result[index] = CGFloat(peak) * invScale
        }
        return result
    }

    public func subwaveform(from start: Double, to end: Double) -> AudioWaveform {
        guard start.isFinite, end.isFinite else {
            return AudioWaveform(samples: Data(), peak: self.peak)
        }
        let lower = max(0.0, min(1.0, start))
        let upper = max(lower, min(1.0, end))
        let numSamples = self.samples.count / 2
        let startIndex = min(numSamples, Int(Double(numSamples) * lower)) * 2
        let endIndex = min(numSamples, Int(Double(numSamples) * upper)) * 2
        guard endIndex > startIndex else {
            return AudioWaveform(samples: Data(), peak: self.peak)
        }
        return AudioWaveform(samples: self.samples.subdata(in: self.samples.startIndex + startIndex ..< self.samples.startIndex + endIndex), peak: self.peak)
    }

    public func isValueEqual(to rhs: AudioWaveform) -> Bool {

        let lhs = self
        return lhs.peak == rhs.peak && lhs.samples == rhs.samples
    }
}

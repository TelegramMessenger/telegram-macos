import Foundation

package struct VideoCaptionAudioWindow {
    package static let timescale: Int32 = 16000
    package let range: Range<Double>
    package let origin: Double
    package let sampleRange: Range<Int>

    package var seekSeconds: Double? {
        range.lowerBound > 0.2 ? range.lowerBound - 0.2 : nil
    }

    package init?(_ range: Range<Double>, origin: Double? = nil) {
        let start = origin ?? range.lowerBound
        guard start >= 0, range.lowerBound >= start, !range.isEmpty, range.upperBound - start <= 91 else { return nil }
        let first = Int(((range.lowerBound - start) * Double(Self.timescale)).rounded())
        let end = Int(((range.upperBound - start) * Double(Self.timescale)).rounded())
        guard first < end else { return nil }
        self.range = range
        self.origin = start
        self.sampleRange = first ..< end
    }

    package func segment(start: Double, end: Double) -> Self? {
        guard start <= end, end > range.lowerBound, start < range.upperBound else { return nil }
        return Self(max(range.lowerBound, start - 1) ..< min(range.upperBound, end + 1), origin: origin)
    }
}

package struct VideoCaptionPCM {
    private let firstSample: Int
    private var inputRate = 0
    private var channelCount = 0
    private var origin = 0.0
    private var received = 0
    private var outputIndex = 0
    private var partialSum = 0
    private var partialCount = 0

    package init(window: VideoCaptionAudioWindow? = nil) {
        firstSample = window?.sampleRange.lowerBound ?? 0
    }

    package mutating func mix(_ data: Data, channels: Int, sampleCount: Int, sampleRate: Int, pts: Double, start: Double, into samples: inout [Float]) -> Bool {
        guard pts.isFinite, start.isFinite, abs(pts - start) < 1e9, (1...8).contains(channels),
              (8000...192000).contains(sampleRate), (1...262144).contains(sampleCount),
              data.count == sampleCount * channels * 2 else { return false }
        let rate = Double(VideoCaptionAudioWindow.timescale)
        let inputsPerOutput = Double(sampleRate) / rate
        let offset = (pts - start) * rate
        if inputRate != sampleRate || channelCount != channels || abs((offset - origin) * inputsPerOutput - Double(received)) > 0.5 {
            inputRate = sampleRate
            channelCount = channels
            origin = offset
            received = 0
            outputIndex = max(firstSample, Int(offset.rounded()))
            partialSum = 0
            partialCount = 0
        }

        func channelSum(_ lower: Int, _ upper: Int) -> Int {
            var value = 0
            for sample in lower * channels ..< upper * channels {
                let byte = data.startIndex + sample * 2
                value += Int(Int16(bitPattern: UInt16(data[byte]) | UInt16(data[byte + 1]) << 8))
            }
            return value
        }

        let base = received
        received += sampleCount
        let outputLimit = firstSample + samples.count
        let end = min(outputLimit, Int((origin + Double(received) / inputsPerOutput).rounded()))
        let first = outputIndex
        if inputsPerOutput < 1 {
            for index in 0 ..< sampleCount {
                if outputIndex >= end { break }
                let next = min(end, Int((origin + Double(base + index + 1) / inputsPerOutput).rounded()))
                guard outputIndex < next else { continue }
                let value = Float(channelSum(index, index + 1)) / Float(channels * 32768)
                while outputIndex < next {
                    samples[outputIndex - firstSample] = value
                    outputIndex += 1
                }
            }
        } else {
            while outputIndex < outputLimit {
                let lower = max(0, Int(((Double(outputIndex) - origin) * inputsPerOutput).rounded()) - base)
                guard lower < sampleCount else { break }
                let upper = Int(((Double(outputIndex + 1) - origin) * inputsPerOutput).rounded()) - base
                let limit = min(upper, sampleCount)
                partialSum += channelSum(lower, limit)
                partialCount += (limit - lower) * channels
                if outputIndex < end {
                    samples[outputIndex - firstSample] = Float(partialSum) / Float(partialCount * 32768)
                }
                guard upper <= sampleCount else { break }
                outputIndex += 1
                partialSum = 0
                partialCount = 0
            }
        }
        return first < end
    }
}

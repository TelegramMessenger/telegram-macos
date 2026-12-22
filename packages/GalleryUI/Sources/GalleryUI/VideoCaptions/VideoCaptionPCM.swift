import Foundation

struct VideoCaptionPCM {
    private var inputRate = 0
    private var channelCount = 0
    private var origin = 0.0
    private var received = 0
    private var outputIndex = 0
    private var partialSum = 0
    private var partialCount = 0

    mutating func mix(_ data: Data, channels: Int, sampleCount: Int, sampleRate: Int, pts: Double, start: Double, into samples: inout [Float]) -> Bool {
        guard pts.isFinite, start.isFinite, abs(pts - start) < 1e9, (1...8).contains(channels),
              (8000...192000).contains(sampleRate), (1...262144).contains(sampleCount),
              data.count == sampleCount * channels * 2 else { return false }
        let inputsPerOutput = Double(sampleRate) / 16000
        let offset = (pts - start) * 16000
        if inputRate != sampleRate || channelCount != channels || abs((offset - origin) * inputsPerOutput - Double(received)) > 0.5 {
            inputRate = sampleRate
            channelCount = channels
            origin = offset
            received = 0
            outputIndex = max(0, Int(offset.rounded()))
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
        let end = min(samples.count, Int((origin + Double(received) / inputsPerOutput).rounded()))
        let first = outputIndex
        if inputsPerOutput < 1 {
            for index in 0 ..< sampleCount {
                if outputIndex >= end { break }
                let next = min(end, Int((origin + Double(base + index + 1) / inputsPerOutput).rounded()))
                guard outputIndex < next else { continue }
                let value = Float(channelSum(index, index + 1)) / Float(channels * 32768)
                while outputIndex < next {
                    samples[outputIndex] = value
                    outputIndex += 1
                }
            }
        } else {
            while outputIndex < samples.count {
                let lower = max(0, Int(((Double(outputIndex) - origin) * inputsPerOutput).rounded()) - base)
                guard lower < sampleCount else { break }
                let upper = Int(((Double(outputIndex + 1) - origin) * inputsPerOutput).rounded()) - base
                let limit = min(upper, sampleCount)
                partialSum += channelSum(lower, limit)
                partialCount += (limit - lower) * channels
                if outputIndex < end {
                    samples[outputIndex] = Float(partialSum) / Float(partialCount * 32768)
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

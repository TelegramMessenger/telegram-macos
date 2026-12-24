import Foundation

let recorderEncoderPacketByteCount = 16000 / 1000 * 60 * 2

private func pcm16Sample(_ bytes: [UInt8], at index: Int) -> Int16 {
    Int16(bitPattern: UInt16(bytes[2 * index]) | UInt16(bytes[2 * index + 1]) << 8)
}

struct RecorderPCM16Upsampler {
    private let ratio: Int
    private var previous: Int16?

    init?(sampleRate: Int32) {
        switch sampleRate {
        case 16000:
            self.ratio = 3
        case 24000:
            self.ratio = 2
        default:
            return nil
        }
    }

    mutating func resample(_ bytes: [UInt8]) -> [UInt8] {
        let sampleCount = bytes.count / 2
        guard sampleCount > 0 else {
            return []
        }
        let firstIndex = self.previous == nil ? 1 : 0
        let groupByteCount = self.ratio * 2
        var current = self.previous ?? pcm16Sample(bytes, at: 0)
        var output = [UInt8](repeating: 0, count: (sampleCount - firstIndex) * groupByteCount)
        var outputIndex = 0
        for index in firstIndex ..< sampleCount {
            let next = pcm16Sample(bytes, at: index)
            self.writeGroup(from: current, to: next, into: &output, at: outputIndex)
            current = next
            outputIndex += groupByteCount
        }
        self.previous = current
        return output
    }

    mutating func finish() -> [UInt8] {
        guard let previous = self.previous else {
            return []
        }
        self.previous = nil
        var output = [UInt8](repeating: 0, count: self.ratio * 2)
        self.writeGroup(from: previous, to: previous, into: &output, at: 0)
        return output
    }

    private func writeGroup(from first: Int16, to second: Int16, into output: inout [UInt8], at offset: Int) {
        let current = Int32(first)
        let next = Int32(second)
        self.writeSample(current, into: &output, at: offset)
        if self.ratio == 3 {
            self.writeSample((2 * current + next) / 3, into: &output, at: offset + 2)
            self.writeSample((current + 2 * next) / 3, into: &output, at: offset + 4)
        } else {
            self.writeSample((current + next) / 2, into: &output, at: offset + 2)
        }
    }

    private func writeSample(_ sample: Int32, into output: inout [UInt8], at offset: Int) {
        let value = UInt16(bitPattern: Int16(sample))
        output[offset] = UInt8(truncatingIfNeeded: value)
        output[offset + 1] = UInt8(value >> 8)
    }
}

func recorderFillEncoderPacket(_ packet: inout [UInt8], from bytes: [UInt8], offset: inout Int) -> Bool {
    let missing = max(0, recorderEncoderPacketByteCount - packet.count)
    let available = max(0, bytes.count - offset)
    let taken = min(missing, available)
    if taken > 0 {
        packet.append(contentsOf: bytes[offset ..< offset + taken])
        offset += taken
    }
    return packet.count >= recorderEncoderPacketByteCount
}

func recorderFinishEncoderPacket(_ tail: inout [UInt8], write: (inout [UInt8]) -> Bool, end: () -> Bool) -> Bool {
    if !tail.isEmpty {
        guard write(&tail) else { return false }
        tail.removeAll()
    }
    return end()
}

struct RecorderWaveformMeter {
    var samples: [Int16] = []
    var peak: Int16 = 0
    var peakCount: Int = 0
    var micLevelPeak: Int16 = 0
    var micLevelPeakCount: Int = 0

    mutating func trim(from start: Double, to end: Double) {
        let lower = min(samples.count, Int(Double(samples.count) * max(0, min(1, start))))
        let upper = min(samples.count, Int(Double(samples.count) * max(0, min(1, end))))
        samples = lower < upper ? Array(samples[lower ..< upper]) : []
        (peak, peakCount) = (0, 0)
    }

    mutating func consume(_ packet: [UInt8], reportMicLevel: (Float) -> Void) {
        var peak = self.peak
        var peakCount = self.peakCount
        var micLevelPeak = self.micLevelPeak
        var micLevelPeakCount = self.micLevelPeakCount
        for index in 0 ..< packet.count / 2 {
            let sample = Int16(clamping: pcm16Sample(packet, at: index).magnitude)
            if peak < sample {
                peak = sample
            }
            peakCount += 1
            if peakCount >= 100 {
                self.samples.append(peak)
                peak = 0
                peakCount = 0
            }
            if micLevelPeak < sample {
                micLevelPeak = sample
            }
            micLevelPeakCount += 1
            if micLevelPeakCount >= 1200 {
                reportMicLevel(Float(micLevelPeak) / 4000.0)
                micLevelPeak = 0
                micLevelPeakCount = 0
            }
        }
        self.peak = peak
        self.peakCount = peakCount
        self.micLevelPeak = micLevelPeak
        self.micLevelPeakCount = micLevelPeakCount
    }
}

func recorderDisplayWaveform(_ source: [Int16], buckets: Int) -> (samples: Data, peak: Int32)? {
    let sourceCount = source.count
    guard sourceCount > 0, buckets > 0 else {
        return nil
    }
    let count = min(buckets, sourceCount)
    var peaks = [Int16](repeating: 0, count: count)
    var sumSamples: Int64 = 0
    for i in 0 ..< count {
        let start = i * sourceCount / count
        let end = min(sourceCount, max(start + 1, (i + 1) * sourceCount / count))
        var bucketPeak: Int16 = 0
        for j in start ..< end {
            bucketPeak = max(bucketPeak, source[j])
        }
        peaks[i] = bucketPeak
        sumSamples += Int64(bucketPeak)
    }

    guard sumSamples > 0 else {
        return nil
    }

    var calculatedPeak = UInt16(Double(sumSamples) * 1.8 / Double(count))
    if calculatedPeak < 2500 {
        calculatedPeak = 2500
    }
    let ceiling = Int16(clamping: Int64(calculatedPeak))

    for i in 0 ..< count {
        peaks[i] = min(peaks[i], ceiling)
    }
    return (recorderPCM16Data(peaks), Int32(ceiling))
}

private func pcm16Bytes(_ samples: [Int16]) -> [UInt8] {
    var bytes = [UInt8]()
    bytes.reserveCapacity(samples.count * 2)
    for sample in samples {
        let value = UInt16(bitPattern: sample)
        bytes.append(UInt8(truncatingIfNeeded: value))
        bytes.append(UInt8(value >> 8))
    }
    return bytes
}

private func pcm16Samples(_ bytes: [UInt8]) -> [Int16] {
    (0 ..< bytes.count / 2).map { pcm16Sample(bytes, at: $0) }
}

func recorderPCM16Data(_ samples: [Int16]) -> Data {
    Data(pcm16Bytes(samples))
}

struct LinearPCM16Resampler {
    private let inputRate: Int
    private let outputRate: Int
    private var phase = 0
    private var previous: Int16?

    init(inputRate: Int, outputRate: Int) {
        self.inputRate = inputRate
        self.outputRate = outputRate
    }

    mutating func resample(_ input: [Int16]) -> [Int16] {
        guard let first = input.first, inputRate > 0, outputRate > 0, max(inputRate, outputRate) <= Int32.max else { return [] }
        var from = previous ?? first
        var output: [Int16] = []
        output.reserveCapacity(input.count * outputRate / inputRate + 1)
        for to in input.dropFirst(previous == nil ? 1 : 0) {
            while phase < outputRate {
                let value = Int(from) * (outputRate - phase) + Int(to) * phase
                output.append(Int16((value + (value < 0 ? -outputRate : outputRate) / 2) / outputRate))
                phase += inputRate
            }
            phase -= outputRate
            from = to
        }
        previous = from
        return output
    }

    mutating func resample(pcm16Bytes bytes: [UInt8]) -> [UInt8] {
        pcm16Bytes(resample(pcm16Samples(bytes)))
    }
}

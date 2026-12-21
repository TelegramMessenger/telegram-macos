import Foundation
import CoreAudio

let recorderEncoderPacketByteCount = 16000 / 1000 * 60 * 2

func recorderPCMBytes(in buffer: AudioBuffer) -> [UInt8] {
    let count = Int(buffer.mDataByteSize)
    guard count > 0, let source = buffer.mData else {
        return []
    }
    var bytes = [UInt8](repeating: 0, count: count)
    memcpy(&bytes, source, count)
    return bytes
}

func recorderUpsampledPCM16(_ bytes: [UInt8], sampleRate: Int32) -> [UInt8] {
    let ratio: Int
    switch sampleRate {
    case 16000:
        ratio = 3
    case 24000:
        ratio = 2
    default:
        return bytes
    }
    let sampleCount = bytes.count / 2
    guard sampleCount > 0 else {
        return []
    }
    var output = [UInt8](repeating: 0, count: sampleCount * ratio * 2)
    var next = Int16(bitPattern: UInt16(bytes[0]) | UInt16(bytes[1]) << 8)
    var outputIndex = 0
    for index in 0 ..< sampleCount {
        let current = next
        if index + 1 < sampleCount {
            next = Int16(bitPattern: UInt16(bytes[2 * index + 2]) | UInt16(bytes[2 * index + 3]) << 8)
        }
        let first = UInt16(bitPattern: current)
        output[outputIndex] = UInt8(truncatingIfNeeded: first)
        output[outputIndex + 1] = UInt8(truncatingIfNeeded: first >> 8)
        if ratio == 3 {
            let second = UInt16(bitPattern: current / 3 + next / 3 * 2)
            let third = UInt16(bitPattern: current / 3 * 2 + next / 3)
            output[outputIndex + 2] = UInt8(truncatingIfNeeded: second)
            output[outputIndex + 3] = UInt8(truncatingIfNeeded: second >> 8)
            output[outputIndex + 4] = UInt8(truncatingIfNeeded: third)
            output[outputIndex + 5] = UInt8(truncatingIfNeeded: third >> 8)
            outputIndex += 6
        } else {
            let second = UInt16(bitPattern: current / 2 + next / 2)
            output[outputIndex + 2] = UInt8(truncatingIfNeeded: second)
            output[outputIndex + 3] = UInt8(truncatingIfNeeded: second >> 8)
            outputIndex += 4
        }
    }
    return output
}

func recorderPCM16Samples(_ bytes: [UInt8], into samples: inout [Int16]) -> Int {
    let sampleCount = bytes.count / 2
    if samples.count < sampleCount {
        samples = [Int16](repeating: 0, count: sampleCount)
    }
    if sampleCount > 0 {
        memcpy(&samples, bytes, sampleCount * 2)
    }
    return sampleCount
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

struct RecorderWaveformMeter {
    var samples: [Int16] = []
    var peak: Int16 = 0
    var peakCount: Int = 0
    var micLevelPeak: Int16 = 0
    var micLevelPeakCount: Int = 0
    private var decoded: [Int16] = []

    mutating func consume(_ packet: [UInt8], reportMicLevel: (Float) -> Void) {
        let sampleCount = recorderPCM16Samples(packet, into: &self.decoded)
        let decoded = self.decoded
        var peak = self.peak
        var peakCount = self.peakCount
        var micLevelPeak = self.micLevelPeak
        var micLevelPeakCount = self.micLevelPeakCount
        for index in 0 ..< sampleCount {
            var sample = decoded[index]
            if sample < 0 {
                if sample == Int16.min {
                    sample = Int16.max
                } else {
                    sample = -sample
                }
            }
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

func recorderPCM16Data(_ samples: [Int16]) -> Data {
    return Data(bytes: samples, count: samples.count * 2)
}

func recorderPCM16Samples(_ data: Data) -> [Int16] {
    var samples: [Int16] = []
    _ = recorderPCM16Samples([UInt8](data), into: &samples)
    return samples
}

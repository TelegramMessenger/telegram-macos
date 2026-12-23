import Foundation
import LiveCaptions
import MediaDecodeXPC

@available(macOS 10.15, *)
struct VoiceTranscriptionSamples {
    private(set) var inputRate: Int?
    private var resampler: CaptionResampler?

    var receivedAudio: Bool {
        resampler != nil
    }

    mutating func append(_ frame: MediaDecodeAudioFrame) -> [Float]? {
        let bytesPerSample = MemoryLayout<Int16>.size
        let samples = frame.data.count / bytesPerSample
        guard frame.format == .int16, frame.sampleCount > 0, frame.channels > 0, frame.sampleRate > 0,
            frame.data.count.isMultiple(of: bytesPerSample), samples.isMultiple(of: frame.channels),
            samples / frame.channels == frame.sampleCount else {
            return nil
        }
        if resampler == nil {
            guard let created = CaptionResampler(inputRate: frame.sampleRate) else {
                return nil
            }
            resampler = created
            inputRate = frame.sampleRate
        }
        guard let resampler, frame.sampleRate == inputRate else {
            return nil
        }
        return resampler.process(monoFloats(frame))
    }

    private func monoFloats(_ frame: MediaDecodeAudioFrame) -> [Float] {
        let bytes = [UInt8](frame.data)
        let bytesPerSample = MemoryLayout<Int16>.size
        let divisor = Float(32_768 * frame.channels)
        var output = [Float](repeating: 0, count: frame.sampleCount)
        for index in output.indices {
            let start = index * frame.channels * bytesPerSample
            var sum: Float = 0
            for channel in 0 ..< frame.channels {
                let offset = start + channel * bytesPerSample
                sum += Float(Int16(bitPattern: UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8))
            }
            output[index] = sum / divisor
        }
        return output
    }
}

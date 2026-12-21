import AVFoundation
import Foundation
import MediaDecodeXPC
import TelegramMedia

@available(macOS 10.15, *)
enum VoiceTranscriptionDecoder {
    private static let sampleRate = 16_000.0

    static func read(path: String, prefix: VoiceTranscriptionPrefix? = nil) async -> [Float]? {
        defer { prefix?.resolve(nil) }
        let cancellation = MediaDecodeOpenCancellation()
        return await withTaskCancellationHandler(operation: {
            guard !Task.isCancelled else { return nil }
            let opened: Result<MediaDecodeStream, MediaDecodeError> = await withCheckedContinuation { continuation in
                openCancellableIsolatedAudio(path: path, cancellation: cancellation) { continuation.resume(returning: $0) }
            }
            guard let stream = try? opened.get() else { return nil }
            defer { stream.close() }
            return await read(stream: stream, prefix: prefix)
        }, onCancel: {
            cancellation.cancel()
        })
    }

    private static func read(stream: MediaDecodeStream, prefix: VoiceTranscriptionPrefix?) async -> [Float]? {
        guard let output = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else { return nil }
        var converter: AVAudioConverter?
        var samples: [Float] = []
        while !Task.isCancelled {
            let result: Result<MediaDecodeOutput?, MediaDecodeError> = await withCheckedContinuation { continuation in
                stream.read { continuation.resume(returning: $0) }
            }
            switch result {
            case .success(.none):
                guard let converter, convert(nil, by: converter, into: &samples), !samples.isEmpty else { return nil }
                prefix?.offer(samples, complete: true)
                return samples
            case let .success(.audio(frame)):
                guard let input = buffer(for: frame) else { return nil }
                if converter == nil {
                    converter = AVAudioConverter(from: input.format, to: output)
                }
                guard let converter, converter.inputFormat == input.format, convert(input, by: converter, into: &samples) else { return nil }
                prefix?.offer(samples, complete: false)
            case .success(.video), .failure:
                return nil
            }
        }
        return nil
    }

    private static func buffer(for frame: MediaDecodeAudioFrame) -> AVAudioPCMBuffer? {
        let bytesPerSample = MemoryLayout<Int16>.size
        let samples = frame.data.count / bytesPerSample
        guard frame.format == .int16, frame.sampleCount > 0, frame.channels > 0, frame.sampleRate > 0,
              frame.data.count.isMultiple(of: bytesPerSample), samples.isMultiple(of: frame.channels),
              samples / frame.channels == frame.sampleCount,
              let count = AVAudioFrameCount(exactly: frame.sampleCount),
              let format = AVAudioFormat(standardFormatWithSampleRate: Double(frame.sampleRate), channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let mono = buffer.floatChannelData?.pointee else { return nil }
        buffer.frameLength = count
        let divisor = 32_768 * Float(frame.channels)
        let source = [UInt8](frame.data)
        for index in 0..<frame.sampleCount {
            let start = index * frame.channels * bytesPerSample
            var sum: Float = 0
            for channel in 0..<frame.channels {
                let offset = start + channel * bytesPerSample
                sum += Float(Int16(bitPattern: UInt16(source[offset]) | UInt16(source[offset + 1]) << 8))
            }
            mono[index] = sum / divisor
        }
        return buffer
    }

    private static func convert(_ input: AVAudioPCMBuffer?, by converter: AVAudioConverter, into samples: inout [Float]) -> Bool {
        let capacity = input.map { UInt32(ceil(Double($0.frameLength) * sampleRate / $0.format.sampleRate)) } ?? 0
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity + 1024) else { return false }
        var pending = input
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, status in
            if let buffer = pending {
                pending = nil
                status.pointee = .haveData
                return buffer
            }
            status.pointee = input == nil ? .endOfStream : .noDataNow
            return nil
        }
        guard status != .error, error == nil, let channel = output.floatChannelData?.pointee else { return false }
        samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
        return true
    }
}

import Foundation
import LiveCaptions
import MediaDecodeXPC
import TelegramMedia

@available(macOS 10.15, *)
enum VoiceTranscriptionDecoder {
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
        var recording = CaptionResampler.Recording()
        var samples: [Float] = []
        while !Task.isCancelled {
            let result: Result<MediaDecodeOutput?, MediaDecodeError> = await withCheckedContinuation { continuation in
                stream.read { continuation.resume(returning: $0) }
            }
            guard !Task.isCancelled else { return nil }
            switch result {
            case .success(.none):
                samples.append(contentsOf: recording.finish())
                guard !samples.isEmpty else { return nil }
                prefix?.offer(samples, complete: true)
                return samples
            case let .success(.audio(frame)):
                guard frame.format == .int16,
                      let mono = recording.append(int16: frame.data, sampleCount: frame.sampleCount,
                                                  channels: frame.channels, sampleRate: frame.sampleRate) else { return nil }
                samples.append(contentsOf: mono)
                prefix?.offer(samples, complete: false)
            case .success(.video), .failure:
                return nil
            }
        }
        return nil
    }
}

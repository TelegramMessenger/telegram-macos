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
        var samples = VoiceTranscriptionSamples()
        var output: [Float] = []
        while !Task.isCancelled {
            let result: Result<MediaDecodeOutput?, MediaDecodeError> = await withCheckedContinuation { continuation in
                stream.read { continuation.resume(returning: $0) }
            }
            switch result {
            case .success(.none):
                guard samples.receivedAudio, !output.isEmpty else { return nil }
                prefix?.offer(output, complete: true)
                return output
            case let .success(.audio(frame)):
                guard let produced = samples.append(frame) else { return nil }
                output.append(contentsOf: produced)
                prefix?.offer(output, complete: false)
            case .success(.video), .failure:
                return nil
            }
        }
        return nil
    }
}

import Foundation
import MediaDecodeXPC
import TelegramMedia
import TelegramRust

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
        var resampler: SpeechResampler?
        var samples: [Float] = []
        while !Task.isCancelled {
            let result: Result<MediaDecodeOutput?, MediaDecodeError> = await withCheckedContinuation { continuation in
                stream.read { continuation.resume(returning: $0) }
            }
            switch result {
            case .success(.none):
                if let resampler, !resampler.finish(into: &samples) { return nil }
                guard !samples.isEmpty else { return nil }
                prefix?.offer(samples, complete: true)
                return samples
            case let .success(.audio(frame)):
                if resampler == nil { resampler = SpeechResampler(from: frame.sampleRate) }
                guard let resampler, resampler.rate == frame.sampleRate, resampler.append(frame, into: &samples) else { return nil }
                prefix?.offer(samples, complete: false)
            case .success(.video), .failure:
                return nil
            }
        }
        return nil
    }

}

private final class SpeechResampler {
    let rate: Int
    private let id: UInt64

    init?(from rate: Int) {
        guard let sampleRate = UInt64(exactly: rate),
              let id = telegram_voice_transcription_open(sampleRate, [], 0).object else { return nil }
        (self.rate, self.id) = (rate, id)
    }

    deinit { _ = loom_bridge_free(id) }

    func append(_ frame: MediaDecodeAudioFrame, into output: inout [Float]) -> Bool {
        guard (1...2).contains(frame.channels), frame.sampleCount > 0, frame.data.count <= 1 << 20, frame.sampleCount <= frame.data.count / (frame.channels * 2), frame.data.count == frame.sampleCount * frame.channels * 2 else { return false }
        let input = [UInt8](frame.data)
        let answer = frame.channels == 1 ? telegram_voice_transcription_mono(id, input, input.count) : telegram_voice_transcription_stereo(id, input, input.count)
        return receive(answer, into: &output)
    }

    func finish(into output: inout [Float]) -> Bool {
        receive(telegram_voice_transcription_finish(id, [], 0), into: &output)
    }

    private func receive(_ answer: TelegramRustAnswer, into output: inout [Float]) -> Bool {
        guard let object = answer.object else { return false }
        defer { _ = loom_bridge_free(object) }
        guard answer.length % 4 == 0 else { return false }
        var values = [Float](repeating: 0, count: answer.length / 4)
        guard loom_bridge_read(object, &values, answer.length) else { return false }
        output += values
        return true
    }
}

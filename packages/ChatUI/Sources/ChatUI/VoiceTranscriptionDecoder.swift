import Foundation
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
        var resampler: SpeechResampler?
        var samples: [Float] = []
        while !Task.isCancelled {
            let result: Result<MediaDecodeOutput?, MediaDecodeError> = await withCheckedContinuation { continuation in
                stream.read { continuation.resume(returning: $0) }
            }
            switch result {
            case .success(.none):
                resampler?.finish(into: &samples)
                guard !samples.isEmpty else { return nil }
                prefix?.offer(samples, complete: true)
                return samples
            case let .success(.audio(frame)):
                guard let mono = mono(frame) else { return nil }
                if resampler == nil { resampler = SpeechResampler(from: Int(frame.sampleRate)) }
                guard resampler?.rate == Int(frame.sampleRate) else { return nil }
                resampler?.append(mono, into: &samples)
                prefix?.offer(samples, complete: false)
            case .success(.video), .failure:
                return nil
            }
        }
        return nil
    }

    private static func mono(_ frame: MediaDecodeAudioFrame) -> [Float]? {
        let source = [UInt8](frame.data), channels = Int(frame.channels), count = Int(frame.sampleCount)
        guard count > 0, channels > 0, frame.sampleRate > 0, source.count == count * channels * 2 else { return nil }
        return (0 ..< count).map { index in
            (0 ..< channels).reduce(Float(0)) { sum, channel in
                let offset = (index * channels + channel) * 2
                return sum + Float(Int16(bitPattern: UInt16(source[offset]) | UInt16(source[offset + 1]) << 8))
            } / (32_768 * Float(channels))
        }
    }
}

struct SpeechResampler {
    let rate: Int
    private let up: Int, down: Int, reach: Int
    private let phases: [[Float]]
    private var input: [Float]
    private var position = 0, received = 0, produced = 0

    init(from rate: Int, to target: Int = 16_000) {
        var (a, b) = (rate, target)
        while b != 0 { (a, b) = (b, a % b) }
        let up = target / a, down = rate / a, cutoff = min(1, Double(up) / Double(down)), reach = Int((16 / cutoff).rounded(.up))
        (self.rate, self.up, self.down, self.reach) = (rate, up, down, reach)
        phases = (0 ..< up).map { phase in
            let taps = (0 ..< reach * 2).map { tap -> Double in
                let distance = Double(tap - reach + 1) - Double(phase) / Double(up), angle = Double.pi * distance * cutoff
                return (angle == 0 ? 1 : sin(angle) / angle) * (0.5 + 0.5 * cos(Double.pi * distance / Double(reach)))
            }
            let gain = taps.reduce(0, +)
            return taps.map { Float($0 / gain) }
        }
        input = Array(repeating: 0, count: reach - 1)
    }

    mutating func append(_ samples: [Float], into output: inout [Float]) {
        received += samples.count
        write(samples, until: .max, into: &output)
    }

    mutating func finish(into output: inout [Float]) {
        write(Array(repeating: 0, count: reach + 1), until: (received * up + down - 1) / down, into: &output)
    }

    private mutating func write(_ samples: [Float], until limit: Int, into output: inout [Float]) {
        input += samples
        while produced < limit, position / up + reach * 2 <= input.count {
            let start = position / up, taps = phases[position % up]
            var sum: Float = 0
            for tap in 0 ..< taps.count { sum += taps[tap] * input[start + tap] }
            output.append(sum)
            (position, produced) = (position + down, produced + 1)
        }
        let used = min(position / up, input.count)
        input.removeFirst(used)
        position -= used * up
    }
}

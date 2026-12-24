import Foundation

final class PortableAACEncoder: PlatformAACEncoder {
    private enum State {
        case idle, finished, failed
        case running(AACStream, rate: Int, channels: Int)
    }

    let primingFrames = Int64(AACTransform.frame)
    private let configuration: PlatformAACEncoderConfiguration
    private var state = State.idle

    init?(configuration: PlatformAACEncoderConfiguration) {
        guard AACBands.rates.contains(configuration.outputSampleRate), (1 ... 2).contains(configuration.outputChannels), configuration.bitRate > 0 else { return nil }
        self.configuration = configuration
    }

    func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformAudioBuffer? { PlatformAudioSampleBuffer(sampleBuffer) }

    func encode(_ buffer: PlatformAudioBuffer) -> [Data]? {
        guard let buffer = buffer as? PlatformAudioSampleBuffer else { return nil }
        if case .idle = state {
            state = AACStream(configuration, inputRate: buffer.rate).map { .running($0, rate: buffer.rate, channels: buffer.channels) } ?? .failed
        }
        guard case let .running(stream, rate, channels) = state else { return nil }
        guard rate == buffer.rate, channels == buffer.channels else {
            state = .failed
            return nil
        }
        return stream.encode(buffer)
    }

    func finish() -> [Data]? {
        switch state {
        case .failed: return nil
        case .idle, .finished:
            state = .finished
            return []
        case let .running(stream, _, _):
            state = .finished
            return stream.finish()
        }
    }
}

private final class AACStream {
    private static let frame = AACTransform.frame
    private static let attacks = (frame + AACTransform.shortFrame) / 2
    private static let lookahead = attacks + 2 * frame
    private static let fullScale: Float = 32768
    private static let loudest = SIMD2<Float>(repeating: 4)
    private static let quietest: Float = 1e-20

    private let channels: Int
    private var resampler: AudioResampler
    private var encoder: AACFrameEncoder
    private var transients: [AACTransients]
    private var pending = [SIMD2<Float>](repeating: .zero, count: frame)
    private var sequence = AACWindowSequence.long
    private var isSudden: Bool?

    init?(_ configuration: PlatformAACEncoderConfiguration, inputRate: Int) {
        guard let encoder = AACFrameEncoder(rate: configuration.outputSampleRate, channels: configuration.outputChannels, bitRate: configuration.bitRate) else { return nil }
        self.encoder = encoder
        channels = configuration.outputChannels
        resampler = AudioResampler(from: inputRate, to: configuration.outputSampleRate)
        transients = [AACTransients](repeating: AACTransients(), count: channels)
    }

    func encode(_ buffer: PlatformAudioSampleBuffer) -> [Data] {
        let sound = stride(from: 0, to: buffer.samples.count, by: buffer.channels).map { index -> SIMD2<Float> in
            let frame = SIMD2(buffer.samples[index], buffer.samples[index + buffer.channels - 1])
            let limited = pointwiseMin(pointwiseMax(frame, -Self.loudest), Self.loudest)
            let audible = limited.replacing(with: 0, where: limited * limited .< Self.quietest) * Self.fullScale
            return channels == 1 ? SIMD2(repeating: audible.sum() / 2) : audible
        }
        resampler.write(sound, into: &pending)
        return drain(pending.count >= Self.lookahead ? (pending.count - Self.lookahead) / Self.frame + 1 : 0)
    }

    func finish() -> [Data] {
        resampler.finish(into: &pending)
        let count = (pending.count + Self.frame - 1) / Self.frame
        pending += repeatElement(.zero, count: Self.lookahead)
        return drain(count)
    }

    private func drain(_ count: Int) -> [Data] {
        let packets = (0 ..< count).map { index -> Data in
            let start = index * Self.frame
            let isSudden = self.isSudden ?? hasTransient(at: start + Self.attacks), isNextSudden = hasTransient(at: start + Self.attacks + Self.frame)
            switch (sequence, isSudden, isNextSudden) {
            case (_, true, _), (.short, _, true): sequence = .short
            case (.short, _, _): sequence = .stop
            case (_, _, true): sequence = .start
            default: sequence = .long
            }
            self.isSudden = isNextSudden
            return encoder.encode((0 ..< channels).map { channel in pending[start ..< start + 2 * Self.frame].map { $0[channel] } }, sequence: sequence)
        }
        pending.removeFirst(count * Self.frame)
        return packets
    }

    private func hasTransient(at start: Int) -> Bool {
        transients.indices.reduce(false) { found, channel in
            transients[channel].find(in: pending[start ..< start + Self.frame].lazy.map { $0[channel] }) || found
        }
    }
}

private struct AACTransients {
    private static let ratio: Float = 8
    private static let quietest: Float = 1e5
    private var last: Float = 0
    private var average: Float = 0

    mutating func find<Samples: Collection>(in samples: Samples) -> Bool where Samples.Element == Float {
        var (found, energy) = (false, Float(0))
        for (index, sample) in samples.enumerated() {
            energy += (sample - last) * (sample - last)
            last = sample
            guard index % AACTransform.shortFrame == AACTransform.shortFrame - 1 else { continue }
            if energy > max(Self.quietest, Self.ratio * average) { found = true }
            (average, energy) = (0.7 * average + 0.3 * energy, 0)
        }
        return found
    }
}

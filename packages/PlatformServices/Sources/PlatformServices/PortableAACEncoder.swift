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
    private let resamples: Bool
    private var resampler: AudioResampler
    private var encoder: AACFrameEncoder
    private var transients: [AACTransients]
    private var pending = [SIMD2<Float>](repeating: .zero, count: frame)
    private var pendingStart = 0
    private var soundBuffer: [SIMD2<Float>] = []
    private var channelBuffers: [[Float]]
    private var sequence = AACWindowSequence.long
    private var isSudden: Bool?

    init?(_ configuration: PlatformAACEncoderConfiguration, inputRate: Int) {
        guard let encoder = AACFrameEncoder(rate: configuration.outputSampleRate, channels: configuration.outputChannels, bitRate: configuration.bitRate) else { return nil }
        self.encoder = encoder
        channels = configuration.outputChannels
        resamples = inputRate != configuration.outputSampleRate
        resampler = AudioResampler(from: inputRate, to: configuration.outputSampleRate)
        transients = [AACTransients](repeating: AACTransients(), count: channels)
        channelBuffers = [[Float]](repeating: [Float](repeating: 0, count: 2 * Self.frame), count: channels)
    }

    func encode(_ buffer: PlatformAudioSampleBuffer) -> [Data] {
        if resamples {
            soundBuffer.removeAll(keepingCapacity: true)
            Self.appendPrepared(buffer.samples, inputChannels: buffer.channels, outputChannels: channels, into: &soundBuffer)
            resampler.write(soundBuffer, into: &pending)
        } else {
            Self.appendPrepared(buffer.samples, inputChannels: buffer.channels, outputChannels: channels, into: &pending)
        }
        let available = pending.count - pendingStart
        return drain(available >= Self.lookahead ? (available - Self.lookahead) / Self.frame + 1 : 0)
    }

    private static func appendPrepared(_ samples: [Float], inputChannels: Int, outputChannels: Int, into target: inout [SIMD2<Float>]) {
        let frameCount = samples.count / inputChannels
        if target.capacity < target.count + frameCount { target.reserveCapacity(target.count + frameCount) }
        if inputChannels == 1 {
            for index in 0 ..< frameCount {
                let sample = samples[index]
                let frame = SIMD2(sample, sample)
                let limited = pointwiseMin(pointwiseMax(frame, -Self.loudest), Self.loudest)
                let audible = limited.replacing(with: 0, where: limited * limited .< Self.quietest) * Self.fullScale
                target.append(outputChannels == 1 ? SIMD2(repeating: audible.sum() / 2) : audible)
            }
        } else {
            var index = 0
            while index < samples.count {
                let frame = SIMD2(samples[index], samples[index + 1])
                let limited = pointwiseMin(pointwiseMax(frame, -Self.loudest), Self.loudest)
                let audible = limited.replacing(with: 0, where: limited * limited .< Self.quietest) * Self.fullScale
                target.append(outputChannels == 1 ? SIMD2(repeating: audible.sum() / 2) : audible)
                index += 2
            }
        }
    }

    func finish() -> [Data] {
        resampler.finish(into: &pending)
        let available = pending.count - pendingStart
        let count = (available + Self.frame - 1) / Self.frame
        pending += repeatElement(.zero, count: Self.lookahead)
        return drain(count)
    }

    private func drain(_ count: Int) -> [Data] {
        guard count > 0 else { return [] }
        var packets: [Data] = []
        packets.reserveCapacity(count)
        let windowLength = 2 * Self.frame
        for index in 0 ..< count {
            let start = pendingStart + index * Self.frame
            let isSudden = self.isSudden ?? hasTransient(at: start + Self.attacks)
            let isNextSudden = hasTransient(at: start + Self.attacks + Self.frame)
            switch (sequence, isSudden, isNextSudden) {
            case (_, true, _), (.short, _, true): sequence = .short
            case (.short, _, _): sequence = .stop
            case (_, _, true): sequence = .start
            default: sequence = .long
            }
            self.isSudden = isNextSudden
            if channels == 1 {
                for offset in 0 ..< windowLength {
                    channelBuffers[0][offset] = pending[start + offset].x
                }
            } else {
                for offset in 0 ..< windowLength {
                    let pair = pending[start + offset]
                    channelBuffers[0][offset] = pair.x
                    channelBuffers[1][offset] = pair.y
                }
            }
            packets.append(encoder.encode(channelBuffers, sequence: sequence))
        }
        pendingStart += count * Self.frame
        if pendingStart >= 4 * Self.frame {
            pending.removeFirst(pendingStart)
            pendingStart = 0
        }
        return packets
    }

    private func hasTransient(at start: Int) -> Bool {
        var found = transients[0].find(in: pending, start: start, channel: 0)
        if channels == 2 {
            found = transients[1].find(in: pending, start: start, channel: 1) || found
        }
        return found
    }
}

private struct AACTransients {
    private static let ratio: Float = 8
    private static let quietest: Float = 1e5
    private var last: Float = 0
    private var average: Float = 0

    mutating func find(in samples: [SIMD2<Float>], start: Int, channel: Int) -> Bool {
        var found = false
        var offset = 0
        while offset < AACTransform.frame {
            var energy: Float = 0
            let blockEnd = offset + AACTransform.shortFrame
            if channel == 0 {
                var i = offset
                while i < blockEnd {
                    let sample = samples[start + i].x
                    let diff = sample - last
                    energy += diff * diff
                    last = sample
                    i += 1
                }
            } else {
                var i = offset
                while i < blockEnd {
                    let sample = samples[start + i].y
                    let diff = sample - last
                    energy += diff * diff
                    last = sample
                    i += 1
                }
            }
            if energy > max(Self.quietest, Self.ratio * average) { found = true }
            average = 0.7 * average + 0.3 * energy
            offset = blockEnd
        }
        return found
    }
}

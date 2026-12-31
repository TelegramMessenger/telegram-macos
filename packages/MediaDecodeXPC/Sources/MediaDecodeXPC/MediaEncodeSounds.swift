import Foundation
import PlatformServices

public final class MediaEncodeSounds: PlatformAACEncoder {
    private enum State {
        case idle, finished, failed
        case running(MediaEncodeSession, rate: Int, channels: Int)
    }

    private static let sampleRates = [8000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000]
    private static let loudest: Float = 4

    public let primingFrames: Int64 = 1024
    private let configuration: PlatformAACEncoderConfiguration
    private let service: IsolatedService
    private let isCancelled: (() -> Bool)?
    private var state = State.idle

    public init?(_ configuration: PlatformAACEncoderConfiguration, service: IsolatedService = Platform.current.isolatedService(.mediaDecode), isCancelled: (() -> Bool)? = nil) {
        guard Self.sampleRates.contains(configuration.outputSampleRate), (1 ... 2).contains(configuration.outputChannels), Int32(exactly: configuration.bitRate).map({ $0 > 0 }) == true else { return nil }
        (self.configuration, self.service, self.isCancelled) = (configuration, service, isCancelled)
    }

    public func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformAudioBuffer? { PlatformAudioSampleBuffer(sampleBuffer) }

    public func encode(_ buffer: PlatformAudioBuffer) -> [Data]? {
        guard let buffer = buffer as? PlatformAudioSampleBuffer else { return nil }
        if case .idle = state { state = open(buffer).map { .running($0, rate: buffer.rate, channels: buffer.channels) } ?? .failed }
        guard case let .running(session, rate, channels) = state else { return nil }
        guard rate == buffer.rate, channels == buffer.channels, let packets = session.write(Self.bytes(buffer.samples)) else {
            state = .failed
            return nil
        }
        return packets.map(\.data)
    }

    public func finish() -> [Data]? {
        switch state {
        case .failed: return nil
        case .idle, .finished:
            state = .finished
            return []
        case let .running(session, _, _):
            let packets = session.finish()
            state = packets == nil ? .failed : .finished
            return packets?.map(\.data)
        }
    }

    private static func bytes(_ samples: [Float]) -> Data {
        var data = Data(capacity: samples.count * 4)
        for sample in samples {
            let bits = min(max(sample, -loudest), loudest).bitPattern
            for shift in [0, 8, 16, 24] as [UInt32] { data.append(UInt8(truncatingIfNeeded: bits >> shift)) }
        }
        return data
    }

    private func open(_ buffer: PlatformAudioSampleBuffer) -> MediaEncodeSession? {
        MediaEncodeSession(.sounds(.init(inputRate: Int32(buffer.rate), inputChannels: Int32(buffer.channels), rate: Int32(configuration.outputSampleRate),
                                         channels: Int32(configuration.outputChannels), bitRate: Int32(configuration.bitRate))), service: service, isCancelled: isCancelled)
    }
}

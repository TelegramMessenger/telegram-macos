import Foundation
import PlatformServices

public struct WindowsAACFormat: Equatable {
    public let inputSampleRate: UInt32
    public let inputChannels: UInt32
    public let sampleRate: UInt32
    public let channels: UInt32
    public let bitRate: UInt32
    public let primingFrames: UInt32
}

public protocol WindowsAACSession: AnyObject {
    func write(_ samples: [Float]) -> [Data]?
    func finish() -> [Data]?
}

public final class WindowsAACEncoder: PlatformAACEncoder {
    private enum State {
        case idle, finished, failed
        case running(WindowsAACSession, rate: Int, channels: Int)
    }

    private static let sampleRates = [32_000, 44_100, 48_000]
    private static let bitRates = [64_000, 96_000, 128_000, 160_000, 192_000]

    public let primingFrames: Int64 = 1024
    private let configuration: PlatformAACEncoderConfiguration
    private let open: (WindowsAACFormat) -> WindowsAACSession?
    private var state = State.idle

    public init?(configuration: PlatformAACEncoderConfiguration, open: @escaping (WindowsAACFormat) -> WindowsAACSession?) {
        guard Self.sampleRates.contains(configuration.outputSampleRate), (1 ... 2).contains(configuration.outputChannels),
              configuration.bitRate > 0 else { return nil }
        self.configuration = configuration
        self.open = open
    }

    public func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformAudioBuffer? { PlatformAudioSampleBuffer(sampleBuffer) }

    public func encode(_ buffer: PlatformAudioBuffer) -> [Data]? {
        guard let buffer = buffer as? PlatformAudioSampleBuffer else { return nil }
        if case .idle = state { state = makeSession(buffer).map { .running($0, rate: buffer.rate, channels: buffer.channels) } ?? .failed }
        guard case let .running(session, rate, channels) = state else { return nil }
        guard rate == buffer.rate, channels == buffer.channels, let packets = session.write(buffer.samples) else {
            state = .failed
            return nil
        }
        return packets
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
            return packets
        }
    }

    private func makeSession(_ buffer: PlatformAudioSampleBuffer) -> WindowsAACSession? {
        for bitRate in Self.bitRates where bitRate >= min(configuration.bitRate, Self.bitRates.max() ?? 0) {
            if let session = open(WindowsAACFormat(
                inputSampleRate: UInt32(buffer.rate), inputChannels: UInt32(buffer.channels), sampleRate: UInt32(configuration.outputSampleRate),
                channels: UInt32(configuration.outputChannels), bitRate: UInt32(bitRate), primingFrames: UInt32(primingFrames)
            )) { return session }
        }
        return nil
    }
}

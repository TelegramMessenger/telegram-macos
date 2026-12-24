import Foundation
import PlatformServices

public final class WindowsAudioSample {
    public let samples: [Float]
    public let channels: Int
    public let sampleRate: Int
    public let time: PlatformVideoTime

    public init(samples: [Float], channels: Int, sampleRate: Int, time: PlatformVideoTime) {
        self.samples = samples
        self.channels = channels
        self.sampleRate = sampleRate
        self.time = time
    }
}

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

private final class WindowsAudioBuffer: PlatformAudioBuffer {
    let samples: [Float]
    let channels: UInt32
    let rate: UInt32
    let endTime: Double
    var frameCount: Int64 { Int64(samples.count / Int(channels)) }
    var sampleRate: Double { Double(rate) }

    init(samples: [Float], channels: UInt32, rate: UInt32, start: Double) {
        self.samples = samples
        self.channels = channels
        self.rate = rate
        endTime = start + Double(samples.count / Int(channels)) / Double(rate)
    }
}

public final class WindowsAACEncoder: PlatformAACEncoder {
    private enum State {
        case idle, finished, failed
        case running(WindowsAACSession, rate: UInt32, channels: UInt32)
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

    public func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformAudioBuffer? {
        guard let sample = sampleBuffer as? WindowsAudioSample, (1 ... 2).contains(sample.channels), (8_000 ... 192_000).contains(sample.sampleRate),
              !sample.samples.isEmpty, sample.samples.count.isMultiple(of: sample.channels) else { return nil }
        return WindowsAudioBuffer(samples: sample.samples.map { $0.isFinite ? $0 : 0 }, channels: UInt32(sample.channels),
                                  rate: UInt32(sample.sampleRate), start: sample.time.seconds)
    }

    public func encode(_ buffer: PlatformAudioBuffer) -> [Data]? {
        guard let buffer = buffer as? WindowsAudioBuffer else { return nil }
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

    private func makeSession(_ buffer: WindowsAudioBuffer) -> WindowsAACSession? {
        for bitRate in Self.bitRates where bitRate >= min(configuration.bitRate, Self.bitRates.max() ?? 0) {
            if let session = open(WindowsAACFormat(
                inputSampleRate: buffer.rate, inputChannels: buffer.channels, sampleRate: UInt32(configuration.outputSampleRate),
                channels: UInt32(configuration.outputChannels), bitRate: UInt32(bitRate), primingFrames: UInt32(primingFrames)
            )) { return session }
        }
        return nil
    }
}

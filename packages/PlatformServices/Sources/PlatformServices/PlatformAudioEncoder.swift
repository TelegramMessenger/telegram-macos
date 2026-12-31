import Foundation

public struct PlatformAACEncoderConfiguration: Equatable {
    public let outputSampleRate: Int
    public let outputChannels: Int
    public let bitRate: Int
    public let cancellation: PlatformMovieCancellation?

    public init(outputSampleRate: Int, outputChannels: Int, bitRate: Int, cancellation: PlatformMovieCancellation? = nil) {
        self.outputSampleRate = outputSampleRate
        self.outputChannels = outputChannels
        self.bitRate = bitRate
        self.cancellation = cancellation
    }
}

public protocol PlatformAudioBuffer: AnyObject {
    var frameCount: Int64 { get }
    var sampleRate: Double { get }
    var endTime: Double { get }
}

public protocol PlatformAACEncoder: AnyObject {
    var primingFrames: Int64 { get }
    func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformAudioBuffer?
    func encode(_ buffer: PlatformAudioBuffer) -> [Data]?
    func finish() -> [Data]?
}

public final class PlatformAudioSample {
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

public final class PlatformAudioSampleBuffer: PlatformAudioBuffer {
    public let samples: [Float]
    public let channels: Int
    public let rate: Int
    public let endTime: Double
    public var frameCount: Int64 { Int64(samples.count / channels) }
    public var sampleRate: Double { Double(rate) }

    public init?(_ sampleBuffer: AnyObject) {
        guard let sample = sampleBuffer as? PlatformAudioSample, (1 ... 2).contains(sample.channels), (8_000 ... 192_000).contains(sample.sampleRate),
              !sample.samples.isEmpty, sample.samples.count.isMultiple(of: sample.channels) else { return nil }
        samples = sample.samples.map { $0.isFinite ? $0 : 0 }
        (channels, rate) = (sample.channels, sample.sampleRate)
        endTime = sample.time.seconds + Double(samples.count / channels) / Double(rate)
    }
}

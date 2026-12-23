import Foundation

public struct PlatformAACEncoderConfiguration: Equatable {
    public let outputSampleRate: Int
    public let outputChannels: Int
    public let bitRate: Int

    public init(outputSampleRate: Int, outputChannels: Int, bitRate: Int) {
        self.outputSampleRate = outputSampleRate
        self.outputChannels = outputChannels
        self.bitRate = bitRate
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

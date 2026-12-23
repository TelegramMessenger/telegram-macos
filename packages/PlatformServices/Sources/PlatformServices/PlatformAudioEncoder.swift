import Foundation

public struct PlatformAudioPCMChunk {
    public let sampleRate: Double
    public let channels: Int
    public let frameCount: Int
    public let interleavedFloat32PCM: Data

    public init(sampleRate: Double, channels: Int, frameCount: Int, interleavedFloat32PCM: Data) {
        self.sampleRate = sampleRate
        self.channels = channels
        self.frameCount = frameCount
        self.interleavedFloat32PCM = interleavedFloat32PCM
    }
}

public struct PlatformAACEncoderConfiguration: Equatable {
    public let inputSampleRate: Double
    public let inputChannels: Int
    public let outputSampleRate: Int
    public let outputChannels: Int
    public let bitRate: Int

    public init(inputSampleRate: Double, inputChannels: Int, outputSampleRate: Int, outputChannels: Int, bitRate: Int) {
        self.inputSampleRate = inputSampleRate
        self.inputChannels = inputChannels
        self.outputSampleRate = outputSampleRate
        self.outputChannels = outputChannels
        self.bitRate = bitRate
    }
}

public protocol PlatformAACEncoder: AnyObject {
    var primingFrames: Int64 { get }
    func encode(interleavedFloat32PCM data: Data) -> [Data]?
    func finish() -> [Data]?
}

import Foundation

public protocol PlatformAudioSamples: AnyObject {
    func makeAudioSample(pcm: Data, sampleCount: Int, position: PlatformSampleTime) -> PlatformMediaSample?
}

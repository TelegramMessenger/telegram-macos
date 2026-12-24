import Foundation

public protocol PlatformAudioSamples: AnyObject {
    func makeAudioSample<Time, Sample: AnyObject>(pcm: Data, sampleCount: Int, position: Time, as type: Sample.Type) -> Sample?
}

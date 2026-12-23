import Foundation

public protocol PlatformAudioSamples: AnyObject {
    // Interleaved 16 bit stereo at 44100 Hz, as the media helper delivers it.
    func makeAudioSample<Time, Sample: AnyObject>(pcm: Data, sampleCount: Int, position: Time, as type: Sample.Type) -> Sample?
}

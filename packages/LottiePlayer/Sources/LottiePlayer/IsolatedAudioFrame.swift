import Foundation
import MediaDecodeXPC

public func isolatedMediaAudioTrackFrame(_ frame: MediaDecodeAudioFrame, reset: Bool) -> MediaTrackFrame? {
    guard !frame.data.isEmpty, frame.sampleCount > 0, frame.sampleRate == 44100, frame.channels == 2 else { return nil }
    return frame.playbackSample().map {
        MediaTrackFrame(type: .audio, sampleBuffer: $0, resetDecoder: reset, decoded: true)
    }
}

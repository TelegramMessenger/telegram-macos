import Foundation
import MediaDecodeXPC
import TelegramMediaPlayer

public extension MediaTrackFrame {
    var positionSeconds: Double { position.seconds }
    var endSeconds: Double { position.seconds + duration.seconds }
    var durationSeconds: Double { duration.seconds }
}

public func isolatedMediaAudioTrackFrame(_ frame: MediaDecodeAudioFrame, reset: Bool) -> MediaTrackFrame? {
    guard !frame.data.isEmpty, frame.sampleCount > 0, frame.sampleRate == 44100, frame.channels == 2 else { return nil }
    return frame.playbackSample().map {
        MediaTrackFrame(type: .audio, sampleBuffer: $0, resetDecoder: reset, decoded: true)
    }
}

import Foundation
import CoreMedia
import MediaDecodeXPC
import TelegramMediaPlayer

public extension MediaTrackFrame {
    var positionSeconds: Double { position.seconds }
    var endSeconds: Double { CMTimeAdd(position, duration).seconds }
    var durationSeconds: Double { duration.seconds }

    func positionOrder(to time: CMTime) -> Int32 {
        CMTimeCompare(position, time)
    }
}

public func isolatedMediaAudioTrackFrame(_ frame: MediaDecodeAudioFrame, reset: Bool) -> MediaTrackFrame? {
    guard !frame.data.isEmpty, frame.sampleCount > 0, frame.sampleRate == 44100, frame.channels == 2 else { return nil }
    return frame.playbackSample().map {
        MediaTrackFrame(type: .audio, sampleBuffer: $0, resetDecoder: reset, decoded: true)
    }
}

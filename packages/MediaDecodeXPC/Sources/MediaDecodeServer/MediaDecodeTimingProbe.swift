import Foundation
import HLSPlayback
import MediaDecodeSession
import MediaDecodeValidation
import MediaDecodeXPC

public enum MediaDecodeTimingProbe {
    static func values(_ timing: HLSFragmentTiming.Info) -> [Int64]? {
        values(audio: timing.audio.map { ($0.start, $0.duration) }, video: timing.video.map { ($0.start, $0.duration) },
               codec: timing.video == nil ? 0 : timing.videoCodecName.flatMap { MediaDecodeTiming.codecNames.firstIndex(of: $0) } ?? 0)
    }

    static func values(_ timing: MDMediaTiming) -> [Int64]? {
        values(audio: timing.hasAudio ? (timing.audioStart, timing.audioDuration) : nil, video: timing.hasVideo ? (timing.videoStart, timing.videoDuration) : nil, codec: Int(timing.videoCodec))
    }

    private static func values(audio: (Double, Double)?, video: (Double, Double)?, codec: Int) -> [Int64]? {
        let words = [audio, video].flatMap { part -> [Int64] in [part == nil ? 0 : 1, MediaDecodeWire.word(part?.0 ?? 0), MediaDecodeWire.word(part?.1 ?? 0)] } + [Int64(codec)]
        return MediaDecodeTiming(values: words) == nil ? nil : words
    }
}

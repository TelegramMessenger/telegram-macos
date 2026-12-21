import Foundation
import Darwin
import HLSPlayback
import MediaDecodeFFmpeg
import MediaDecodeXPC
import MediaDecodeTransport

public enum MediaDecodeTimingProbe {
    public static func read(file: FileHandle, fragment: Bool) -> Data? {
        if fragment, let data = fragmentBytes(file.fileDescriptor), let timing = HLSFragmentTiming.parse(data) {
            return wire(audio: timing.audio.map { ($0.start, $0.duration) }, video: timing.video.map { ($0.start, $0.duration) }, codec: timing.videoCodecName.flatMap { MediaDecodeTiming.codecNames.firstIndex(of: $0) } ?? 0)
        }
        var timing = MDMediaTiming()
        guard MDProbeTiming(file.fileDescriptor, &timing) else { return nil }
        return wire(audio: timing.hasAudio ? (timing.audioStart, timing.audioDuration) : nil, video: timing.hasVideo ? (timing.videoStart, timing.videoDuration) : nil, codec: Int(timing.videoCodec))
    }

    private static func wire(audio: (Double, Double)?, video: (Double, Double)?, codec: Int) -> Data? {
        let audioStart = audio?.0 ?? 0
        let audioDuration = audio?.1 ?? 0
        let videoStart = video?.0 ?? 0
        let videoDuration = video?.1 ?? 0
        guard audio != nil || video != nil, (0 ..< MediaDecodeTiming.codecNames.count).contains(codec),
              audioStart.isFinite, audioDuration.isFinite, videoStart.isFinite, videoDuration.isFinite,
              audioDuration >= 0, videoDuration >= 0 else { return nil }
        return MediaDecodeWire.encode([audio == nil ? 0 : 1, Int64(bitPattern: audioStart.bitPattern), Int64(bitPattern: audioDuration.bitPattern), video == nil ? 0 : 1, Int64(bitPattern: videoStart.bitPattern), Int64(bitPattern: videoDuration.bitPattern), Int64(codec)])
    }

    private static func fragmentBytes(_ descriptor: Int32) -> Data? {
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size <= 64 * 1024 * 1024 else { return nil }
        return MDFileCopyBytes(descriptor, Int(info.st_size)) as Data?
    }
}

import Foundation
import AVFoundation
import MediaDecodeXPC

func mediaLabMetadata(client: MediaDecodeClient, fixtures: URL) -> Bool {
    for name in ["h264.mp4", "hevc.mp4"] {
        let url = fixtures.appendingPathComponent(name)
        let asset = AVURLAsset(url: url)
        guard let video = asset.tracks(withMediaType: .video).first, let audio = asset.tracks(withMediaType: .audio).first else { return false }
        let reply = MediaLabReply<Result<MediaDecodeMetadata, MediaDecodeError>>()
        client.metadata(path: url.path, completion: reply.finish)
        guard let metadata = try? reply.wait().get() else { return false }
        let size = video.naturalSize.applying(video.preferredTransform)
        guard metadata.hasVideo, metadata.hasAudio, metadata.duration == asset.duration.seconds,
              metadata.audioDuration == audio.timeRange.duration.seconds, metadata.audioStart == audio.timeRange.start.seconds,
              metadata.displaySize == CGSize(width: abs(size.width), height: abs(size.height)) else { return false }
    }
    return true
}

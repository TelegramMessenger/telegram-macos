import Foundation
import AVFoundation
import MediaDecodeXPC
#if canImport(MediaLabBetaExport)
import MediaLabBetaExport
#endif

func mediaLabExport(client: MediaDecodeClient?, path: String, audio: Bool) -> MediaLabMeasurement {
    let result = MediaLabMeasurement()
    let start = mediaLabNow()
    do {
        let next: () throws -> CMSampleBuffer?
        let completed: () -> Bool
        let close: () -> Void
        if let client {
            let reply = MediaLabReply<Result<MediaDecodeStream, MediaDecodeError>>()
            client.openAsset(path: path, audio: audio, start: 0.25, end: 1.25, sampleRate: 0, completion: reply.finish)
            let stream = try reply.wait().get()
            next = {
                let reply = MediaLabReply<Result<MediaDecodeOutput?, MediaDecodeError>>()
                stream.read(completion: reply.finish)
                return try reply.wait().get().map { try mediaLabSample($0) }
            }
            completed = { true }
            close = stream.close
        } else {
            #if canImport(MediaLabBetaExport)
            guard let source = MediaLabBetaExportReader(path: path, audio: audio, start: 0.25, end: 1.25) else { throw MediaLabFailure.message("Beta export open failed") }
            next = source.next
            completed = { source.completed }
            close = {}
            #else
            throw MediaLabFailure.message("Pinned export comparator missing")
            #endif
        }
        defer { close() }
        result.total = mediaLabNow() - start
        for _ in 0 ..< 100_000 {
            let before = mediaLabNow()
            let sample = try next()
            let elapsed = mediaLabNow() - before
            result.total += elapsed
            guard let sample else { result.eof = completed(); break }
            if result.outputs == 0 { result.firstFrame = mediaLabNow() - start }
            result.steps.append(elapsed)
            result.appendSample(sample)
        }
    } catch { result.error = String(describing: error) }
    return result
}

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

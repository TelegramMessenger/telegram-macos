#if !canImport(MacVideoPixels)
import Foundation
import PlatformServices

public final class MediaDecodeVideoMedia: PlatformVideoMedia {
    private let client: MediaDecodeClient
    private let contents: MediaDecodeEditingSource
    private let encoders: PlatformMovieEncoders

    public init(client: MediaDecodeClient = .shared, encoders: PlatformMovieEncoders = MediaEncoders.movies()) {
        (self.client, contents, self.encoders) = (client, MediaDecodeEditingSource(client: client), encoders)
    }

    public func sizeAndDuration(path: String) -> (size: CGSize, duration: Double)? {
        guard let film = contents.contents(of: URL(fileURLWithPath: path)), let picture = film.picture else { return nil }
        let shown = picture.transform.transform(NSSize(width: picture.size.width, height: picture.size.height))
        return (CGSize(width: abs(shown.width), height: abs(shown.height)), film.duration.seconds)
    }

    public func previewImage(path: String, pathExtension _: String, maximumSize: CGSize, seconds: Double,
                             openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformImage? {
        guard let cursor = open(path, openByteSource) else { return nil }
        if seconds > 0 {
            guard let time = PlatformVideoTime(seconds: seconds, timescale: MediaDecodeEditingSource.timescale), cursor.seek(to: time) else { return nil }
        }
        guard case let .next(shot) = cursor.read() else { return nil }
        return Self.image(shot.frame, cursor.info, maximumSize: maximumSize)
    }

    public func makeFrameReader(path: String, pathExtension _: String, targetFps: Int,
                                openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformVideoFrameReader? {
        guard targetFps > 0, let cursor = open(path, openByteSource), cursor.info.durationSeconds > 0 else { return nil }
        let info = cursor.info
        return SteppedVideoFrameReader(duration: info.durationSeconds, frameRate: info.frameRate, targetFps: targetFps,
                                       rewind: { PlatformVideoTime(ticks: 0, timescale: 1).map { cursor.seek(to: $0) } ?? false },
                                       next: {
                                           guard case let .next(shot) = cursor.read() else { return nil }
                                           return { MediaDecodeVideoMedia.image(shot.frame, info, maximumSize: .zero) }
                                       })
    }

    public func makeFrameWriter(url: URL, size: CGSize, fps: Int) -> PlatformVideoFrameWriter? {
        SteppedVideoFrameWriter(url: url, size: size, fps: fps) { [encoders] in PortableMovieWriter($0, $1, encoders) }
    }

    public func image(fromSampleBuffer sampleBuffer: AnyObject) -> PlatformImage? {
        guard case let .video(surface)? = (sampleBuffer as? MediaDecodeSampleBuffer)?.content else { return nil }
        return surface.image
    }

    fileprivate static func image(_ frame: MediaDecodeVideoFrame, _ info: MediaDecodeInfo, maximumSize: CGSize) -> PlatformImage? {
        let unlimited = CGFloat(MediaDecodeLimits.maximumSide)
        let limit = maximumSize.width > 0 && maximumSize.height > 0 ? maximumSize : CGSize(width: unlimited, height: unlimited)
        let upright = info.sampleAspectRatio == 1 && info.rotationRadians == 0 && info.displayMatrix.map { ($0.a, $0.b, $0.c, $0.d) == (1, 0, 0, 1) } ?? true
        if upright, let surface = frame.pixels.native, CGFloat(surface.width) <= limit.width, CGFloat(surface.height) <= limit.height { return surface.image }
        return frame.image(info: info, maximumSize: limit)
    }

    private func open(_ path: String, _ openByteSource: (() -> PlatformVideoByteSource?)?) -> MediaDecodeCursor? {
        let input: MediaDecodeInputSource, size: Int64, identity: String
        if let openByteSource {
            guard let source = openByteSource() else { return nil }
            (input, size, identity) = (MediaDecodeByteInput(source), source.size, "bytes:\(source.size):\(path)")
        } else {
            guard let file = MediaDecodeFile(path: path) else { return nil }
            (input, size, identity) = (MediaDecodeFileInput(file), file.size, file.key)
        }
        return MediaDecodeWait.value {
            self.client.open(input: input, size: size, identity: identity, audio: false, hardware: false, prefetchVideo: true, completion: $0)
        }.map(MediaDecodeCursor.init)
    }
}

private final class MediaDecodeByteInput: MediaDecodeInputSource {
    private let source: PlatformVideoByteSource
    private let queue = DispatchQueue(label: "org.telegram.MediaDecode.byte-input", qos: .userInitiated)

    init(_ source: PlatformVideoByteSource) { self.source = source }

    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        queue.async { [source] in
            guard offset >= 0, offset <= source.size, count > 0, count <= MediaDecodeNeed.maximumBytes else { return reply(nil) }
            let length = Int(min(Int64(count), source.size - offset))
            guard length > 0 else { return reply(Data()) }
            reply(source.read(offset, length).flatMap { $0.count <= length ? $0 : nil })
        }
    }
}
#endif

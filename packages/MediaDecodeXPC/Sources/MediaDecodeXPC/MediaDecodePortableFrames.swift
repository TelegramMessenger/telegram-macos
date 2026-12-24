#if !canImport(CoreVideo)
import Foundation
import LoomCore
import PlatformServices

public typealias MediaPixelBuffer = MediaPlaneBuffer
typealias MediaDecodeSurface = MediaPlaneBuffer

public final class MediaDecodeSampleBuffer {
    public enum Content {
        case video(MediaPlaneBuffer)
        case audio(Data, sampleCount: Int)
    }

    public let content: Content
    public let position: MediaTime
    public let duration: MediaTime

    public init(_ content: Content, position: MediaTime, duration: MediaTime) { (self.content, self.position, self.duration) = (content, position, duration) }
}

extension MediaDecodeTimestamp {
    public init?(_ time: MediaTime) {
        guard time.isNumeric else { return nil }
        self.init(value: time.value, timescale: time.timescale)
    }

    var mediaTime: MediaTime { MediaTime(value: value, timescale: timescale) }

    public func adding(_ time: Self) -> Self? { Self(mediaTime + time.mediaTime) }
}

public struct MediaDecodeVideoSampleTiming {
    public let position: MediaDecodeTimestamp?
    public let duration: MediaDecodeTimestamp?
    public let endSeconds: Double

    public static func times(of sample: MediaDecodeSampleBuffer) -> (position: MediaTime, duration: MediaTime)? { (sample.position, sample.duration) }

    public init(_ sample: MediaDecodeSampleBuffer) {
        position = MediaDecodeTimestamp(sample.position)
        duration = MediaDecodeTimestamp(sample.duration)
        endSeconds = sample.position.seconds + sample.duration.seconds
    }
}

extension MediaDecodeVideoFrame {
    public var presentationTimestamp: MediaDecodeTimestamp? { MediaDecodeTimestamp(pts) }

    public func displaySample(pixelBuffer: MediaPixelBuffer, offset: MediaDecodeTimestamp) -> MediaDecodeSampleBuffer? {
        MediaDecodeSampleBuffer(.video(pixelBuffer), position: pts + offset.mediaTime, duration: duration)
    }
}

extension MediaDecodeAudioFrame {
    public var endTimeSeconds: Double { (pts + MediaTime(value: Int64(sampleCount), timescale: Int32(clamping: sampleRate))).seconds }

    public func presentationSampleIndex(rate: Int32) -> Int64? {
        guard pts.isNumeric, rate > 0 else { return nil }
        let (scaled, overflow) = pts.value.multipliedReportingOverflow(by: Int64(rate)), scale = Int64(pts.timescale)
        guard !overflow else { return Int64(exactly: (pts.seconds * Double(rate)).rounded(.awayFromZero)) }
        return scaled / scale + (scaled % scale == 0 ? 0 : scaled.signum())
    }

    public func playbackSample() -> MediaDecodeSampleBuffer? { MediaDecodeSampleBuffer(.audio(data, sampleCount: sampleCount), position: pts, duration: duration) }
}

struct MediaDecodeFrames {
    let reply: MediaDecodeReply
    let surface: MediaPlaneBuffer?

    init?(_ message: IsolatedMessage) {
        guard let parts = IsolatedInlineBulk(message), let reply = MediaDecodeReply(parts.head) else { return nil }
        self.reply = reply
        guard parts.count > 0 else {
            surface = nil
            return
        }
        guard let bytes = parts.copyBytes(), let surface = IsolatedReader.read(bytes, { reader -> MediaPlaneBuffer in
            guard let format = MediaPlaneBuffer.Format(rawValue: try reader.integer()) else { throw IsolatedFailureCode.malformedInput }
            let width = Int(try reader.integer(UInt32.self)), height = Int(try reader.integer(UInt32.self))
            guard let buffer = MediaPlaneBuffer(format: format, width: width, height: height, bytes: [UInt8](try reader.slice(maximum: bytes.count))) else { throw IsolatedFailureCode.malformedInput }
            return buffer
        }) else { return nil }
        self.surface = surface
    }

    static func message(_ reply: MediaDecodeReply, _ surface: MediaPlaneBuffer? = nil) -> IsolatedMessage {
        var writer = IsolatedWriter(capacity: (surface?.bytes.count ?? 0) + 16)
        if let surface {
            for value in [surface.format.rawValue, UInt32(surface.width), UInt32(surface.height)] { writer.put(value) }
            writer.put(Data(surface.bytes))
        }
        return IsolatedInlineBulk.message(head: reply.data, bulk: writer.data)
    }

    static let maximumReplyBytes = IsolatedFrame.maximumPayloadBytes
    static func attachments(_: Int) -> IsolatedAttachmentCount { .none }
    static func count(in message: IsolatedMessage) -> Int { IsolatedInlineBulk(message).map { $0.count > 0 ? 1 : 0 } ?? 0 }

    static func buffer(_ surface: MediaPlaneBuffer, color: MediaPlaneBuffer.Color, chromaLeft _: Bool, lease: @autoclosure () -> AnyObject) -> MediaPlaneBuffer? {
        surface.color = color
        surface.lease = lease()
        return surface
    }

    static func picture(_ surface: MediaPlaneBuffer, colorSpace _: Int64, sourceSize: CGSize, maximumSize: CGSize) -> MediaPlaneBuffer? {
        guard surface.width <= Int(maximumSize.width), surface.height <= Int(maximumSize.height), surface.format == .bgra else { return nil }
        surface.sourceSize = sourceSize
        return surface
    }
}

public enum MediaDecodePixels {
    static func prewarm() {}

    public static func webm(_ buffer: MediaPlaneBuffer, width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool, softwareVP9 _: Bool = false) -> Data? {
        guard MediaDecodeLimits.validDimensions(width: width, height: height), bytesPerRow >= width * 4, bytesPerRow <= MediaDecodeLimits.maximumSurfaceBytes / height else { return nil }
        let source = Data(buffer.bgra(premultiplied: !unpremultiply))
        let pixels = PlatformImage(width: buffer.width, height: buffer.height, pixels: PlatformPixels(premultipliedRGBA: source))
            .flatMap { width == buffer.width && height == buffer.height ? source : $0.pixels(width: width, height: height)?.premultipliedRGBA }
        guard let pixels, bytesPerRow > width * 4 else { return pixels }
        let padding = Data(count: bytesPerRow - width * 4)
        return (0 ..< height).reduce(into: Data(capacity: bytesPerRow * height)) { $0 += pixels[$1 * width * 4 ..< ($1 + 1) * width * 4] + padding }
    }
}

public enum MediaDecodeImages {
    private static let renderer = Platform.current.pictures.renderer(managesColor: false, keepsIntermediates: false)

    public static func thumbnailSourceSize(_ buffer: MediaPlaneBuffer) -> CGSize? { buffer.sourceSize }

    public static func thumbnailImage(_ buffer: MediaPlaneBuffer) -> LoomPixelImage? {
        buffer.format == .bgra ? LoomPixelImage(width: buffer.width, height: buffer.height, bytesPerRow: buffer.width * 4, pixels: buffer.bytes) : nil
    }

    static func sourceImage(_ buffer: MediaPlaneBuffer) -> PlatformPicture? {
        var pixels = buffer.bgra()
        for index in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(index, index + 2) }
        return PlatformImage(width: buffer.width, height: buffer.height, pixels: PlatformPixels(premultipliedRGBA: Data(pixels))).map { Platform.current.pictures.picture($0) }
    }

    public static func image(_ frame: MediaDecodeVideoFrame, info: MediaDecodeInfo, maximumSize: CGSize, allowUpscaling: Bool = false) -> PlatformImage? {
        guard let source = sourceImage(frame.pixelBuffer), let image = preparedImage(source, info: info, maximumSize: maximumSize, allowUpscaling: allowUpscaling) else { return nil }
        return renderer.image(image, in: image.extent)
    }
}
#endif

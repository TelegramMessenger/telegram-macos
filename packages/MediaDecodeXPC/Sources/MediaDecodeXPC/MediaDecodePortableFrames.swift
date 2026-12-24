#if !canImport(CoreVideo)
import Foundation
import PlatformServices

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

    public func displaySample(pixelBuffer: MediaPlaneBuffer, offset: MediaDecodeTimestamp) -> MediaDecodeSampleBuffer? {
        MediaDecodeSampleBuffer(.video(pixelBuffer), position: pts + offset.mediaTime, duration: duration)
    }
}

extension PlatformVideoPixels {
    public var native: MediaPlaneBuffer? { self as? MediaPlaneBuffer }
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

    static func prewarm() {}

    static func pixels(_ surface: MediaPlaneBuffer, color: MediaPlaneBuffer.Color, chromaLeft _: Bool, lease: @autoclosure () -> AnyObject) -> PlatformVideoPixels? {
        surface.color = color
        surface.lease = lease()
        return surface
    }

    static func still(_ surface: MediaPlaneBuffer, colorSpace _: Int64, maximumSize: CGSize) -> PlatformImage? {
        guard surface.width <= Int(maximumSize.width), surface.height <= Int(maximumSize.height), surface.format == .bgra else { return nil }
        return surface.image
    }

    static func image(_ pixels: PlatformVideoPixels, info: MediaDecodeInfo, maximumSize: CGSize, allowUpscaling: Bool) -> PlatformImage? {
        guard let source = (pixels as? MediaPlaneBuffer)?.image, let image = preparedImage(Platform.current.pictures.picture(source), info: info, maximumSize: maximumSize, allowUpscaling: allowUpscaling) else { return nil }
        return renderer.image(image, in: image.extent)
    }

    private static let renderer = Platform.current.pictures.renderer(managesColor: false, keepsIntermediates: false)

    private static func preparedImage(_ source: PlatformPicture, info: MediaDecodeInfo, maximumSize: CGSize, allowUpscaling: Bool) -> PlatformPicture? {
        let shown = info.displayMatrix.map { AffineTransform(m11: $0.a, m12: $0.b, m21: $0.c, m22: $0.d, tX: $0.tx, tY: $0.ty) } ?? AffineTransform(rotationByRadians: info.rotationRadians)
        var image = source.transformed(by: AffineTransform(scaleByX: CGFloat(info.sampleAspectRatio), byY: 1)).transformed(by: shown)
        let extent = image.extent
        guard !extent.isInfinite, !extent.isNull, extent.width > 0, extent.height > 0 else { return nil }
        image = image.transformed(by: AffineTransform(translationByX: -extent.minX, byY: -extent.minY))
        let scale = min(allowUpscaling ? CGFloat.greatestFiniteMagnitude : 1, maximumSize.width / extent.width, maximumSize.height / extent.height)
        guard scale.isFinite, scale > 0 else { return nil }
        return image.transformed(by: AffineTransform(scale: scale))
    }
}

extension MediaPlaneBuffer: PlatformVideoPixels {
    var image: PlatformImage? {
        PlatformImage(data: Data(bgra()), layout: PlatformPixelLayout(width: width, height: height, bytesPerRow: width * 4, format: .bgra8))
    }

    public func bgra(width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool) -> Data? {
        guard MediaDecodeLimits.validDimensions(width: width, height: height), bytesPerRow >= width * 4, bytesPerRow <= MediaDecodeLimits.maximumSurfaceBytes / height else { return nil }
        let source = Data(bgra(premultiplied: !unpremultiply))
        let pixels = width == self.width && height == self.height ? source : PlatformImage(width: self.width, height: self.height, pixels: PlatformPixels(premultipliedRGBA: source))?
            .pixels(width: width, height: height)?.premultipliedRGBA
        guard let pixels, bytesPerRow > width * 4 else { return pixels }
        let padding = Data(count: bytesPerRow - width * 4)
        return (0 ..< height).reduce(into: Data(capacity: bytesPerRow * height)) { $0 += pixels[$1 * width * 4 ..< ($1 + 1) * width * 4] + padding }
    }
}
#endif

#if !canImport(MacVideoPixels) || LOOM_PORTABLE
import Foundation
import PlatformServices

public final class MediaDecodeSampleBuffer: PlatformMediaSample {
    public enum Content {
        case video(MediaPlaneBuffer)
        case audio(Data, sampleCount: Int)
    }

    public let content: Content
    public let position: MediaTime
    public let duration: MediaTime
    public var sampleTimes: (position: PlatformSampleTime, duration: PlatformSampleTime) { (position.sampleTime, duration.sampleTime) }

    public init(_ content: Content, position: MediaTime, duration: MediaTime) { (self.content, self.position, self.duration) = (content, position, duration) }
}

extension MediaDecodeVideoFrame {
    public func displaySample(pixelBuffer: MediaPlaneBuffer, offset: MediaDecodeTimestamp) -> MediaDecodeSampleBuffer? {
        MediaDecodeSampleBuffer(.video(pixelBuffer), position: pts + offset.mediaTime, duration: duration)
    }
}

extension PlatformVideoPixels {
    public var native: MediaPlaneBuffer? { self as? MediaPlaneBuffer }
}

extension MediaDecodeAudioFrame {
    public func playbackSample() -> MediaDecodeSampleBuffer? { MediaDecodeSampleBuffer(.audio(data, sampleCount: sampleCount), position: pts, duration: duration) }
}

#if !canImport(MacVideoPixels)
public typealias MediaDecodeSurface = MediaPlaneBuffer

public struct MediaDecodeFrames {
    let reply: MediaDecodeReply
    private let picture: Picture?
    var surface: MediaPlaneBuffer? {
        picture.flatMap { MediaPlaneBuffer(format: $0.format, width: $0.width, height: $0.height, bytes: [UInt8]($0.bytes)) }
    }

    private struct Picture {
        static let headerBytes = 16
        let format: MediaPlaneBuffer.Format
        let width: Int
        let height: Int
        let bytes: Data

        init(_ reader: inout IsolatedReader) throws {
            guard let format = MediaPlaneBuffer.Format(rawValue: try reader.integer()) else { throw IsolatedFailureCode.malformedInput }
            self.format = format
            width = Int(try reader.integer(UInt32.self))
            height = Int(try reader.integer(UInt32.self))
            try reader.check(MediaDecodeLimits.validDimensions(width: width, height: height))
            bytes = try reader.slice(maximum: IsolatedFrame.maximumPayloadBytes)
            try reader.check(bytes.count == MediaPlaneBuffer.byteCount(format, width: width, height: height))
        }
    }

    init?(_ message: IsolatedMessage) {
        guard let parts = IsolatedInlineBulk(message), let reply = MediaDecodeReply(parts.head) else { return nil }
        self.reply = reply
        guard parts.count > 0 else {
            picture = nil
            return
        }
        guard let picture = IsolatedReader.read(parts.bytes, { try Picture(&$0) }) else { return nil }
        self.picture = picture
    }

    public static func message(_ reply: MediaDecodeReply, _ surface: MediaPlaneBuffer? = nil) -> IsolatedMessage {
        IsolatedInlineBulk.message(head: reply.data, bulkCount: surface.map { Picture.headerBytes + $0.bytes.count } ?? 0) { writer in
            guard let surface else { return }
            for value in [surface.format.rawValue, UInt32(surface.width), UInt32(surface.height)] { writer.put(value) }
            writer.put(surface.bytes)
        }
    }

    func answers(_ kind: MediaDecodeCommand.Kind, surfaces: Int) -> Bool {
        if kind.takesFile, reply.status == .waiting || reply.status == .busy { return reply.answers(.open, surfaces: surfaces) }
        if kind == .supply { return ([.supply, .timing, .metadata, .artwork] as [MediaDecodeCommand.Kind]).contains { reply.answers($0, surfaces: surfaces) } }
        return reply.answers(kind, surfaces: surfaces)
    }

    static func accepts(_ kind: MediaDecodeCommand.Kind, _ request: Data) -> Bool { MediaDecodePortableCommand(kind, request) != nil }
    static func requestAttachments(_: MediaDecodeCommand.Kind) -> IsolatedAttachmentCount { .none }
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
}
#endif

extension MediaDecodeFrames {
    static func image(_ pixels: PlatformVideoPixels, info: MediaDecodeInfo, maximumSize: CGSize, allowUpscaling: Bool) -> PlatformImage? {
        guard let source = (pixels as? MediaPlaneBuffer)?.image, let image = preparedImage(Platform.current.pictures.picture(source), info: info, maximumSize: maximumSize, allowUpscaling: allowUpscaling) else { return nil }
        return renderer.image(image, in: image.extent)
    }

    private static let renderer = Platform.current.pictures.renderer(managesColor: false, keepsIntermediates: false)

    private static func preparedImage(_ source: PlatformPicture, info: MediaDecodeInfo, maximumSize: CGSize, allowUpscaling: Bool) -> PlatformPicture? {
        let turn = AffineTransform(m11: info.turn.m11, m12: -info.turn.m12, m21: -info.turn.m21, m22: info.turn.m22, tX: 0, tY: 0)
        var image = source.transformed(by: AffineTransform(scaleByX: CGFloat(info.sampleAspectRatio), byY: 1)).transformed(by: turn)
        let extent = image.extent
        guard [extent.size.width, extent.size.height].allSatisfy({ $0 > 0 && $0 < .greatestFiniteMagnitude }) else { return nil }
        image = image.transformed(by: AffineTransform(translationByX: -extent.origin.x, byY: -extent.origin.y))
        let scale = min(allowUpscaling ? CGFloat.greatestFiniteMagnitude : 1, maximumSize.width / extent.size.width, maximumSize.height / extent.size.height)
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

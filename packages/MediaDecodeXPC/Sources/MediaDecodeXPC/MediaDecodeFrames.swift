#if canImport(CoreMedia)
import CoreMedia
import Foundation
import IOSurface
import PlatformServices

public typealias MediaPixelBuffer = CVPixelBuffer
public typealias MediaDecodeSampleBuffer = CMSampleBuffer
typealias MediaDecodeSurface = IOSurface

struct MediaDecodeFrames {
    let reply: MediaDecodeReply
    let surface: MediaDecodeSurface?

    init?(_ message: IsolatedMessage) {
        guard let reply = MediaDecodeReply(message.data) else { return nil }
        (self.reply, surface) = (reply, message.attachments.surfaces.first as? IOSurface)
    }

    static let maximumReplyBytes = MediaDecodeReply.maximumBytes
    static func attachments(_ maximum: Int) -> IsolatedAttachmentCount { IsolatedAttachmentCount(surfaces: 0 ... maximum) }
    static func count(in message: IsolatedMessage) -> Int { message.attachments.surfaces.count }

    static func buffer(_ surface: IOSurface, color: MediaPlaneBuffer.Color, chromaLeft: Bool, lease: @autoclosure () -> AnyObject) -> CVPixelBuffer? {
        guard let buffer = MediaDecodeLimits.pixelBuffer(surface),
              MediaDecodeVideoColor.attach(matrix: color.matrix, primaries: color.primaries, transfer: color.transfer, chromaLeft: chromaLeft, to: buffer) else { return nil }
        CVBufferSetAttachment(buffer, "org.telegram.MediaDecode.lease" as CFString, lease(), .shouldNotPropagate)
        return buffer
    }

    static func picture(_ surface: IOSurface, colorSpace: Int64, sourceSize: CGSize, maximumSize: CGSize) -> CVPixelBuffer? {
        guard surface.width <= Int(maximumSize.width), surface.height <= Int(maximumSize.height), surface.pixelFormat == kCVPixelFormatType_32BGRA,
              let buffer = MediaDecodeLimits.pixelBuffer(surface), let colorSpace = MediaDecodeImages.thumbnailColorSpace(colorSpace) else { return nil }
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
        CVBufferSetAttachment(buffer, "org.telegram.MediaDecode.sourceSize" as CFString, [Double(sourceSize.width), Double(sourceSize.height)] as CFArray, .shouldPropagate)
        return buffer
    }
}
#endif

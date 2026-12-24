#if !LOOM_PORTABLE && os(macOS)
import Foundation
import PlatformMediaMac
import PlatformServices

public typealias MediaPixelBuffer = MacMediaPixelBuffer
public typealias MediaDecodeSampleBuffer = MacMediaSampleBuffer
typealias MediaDecodeSurface = MacMediaSurface

struct MediaDecodeFrames {
    let reply: MediaDecodeReply
    let surface: MediaDecodeSurface?

    init?(_ message: IsolatedMessage) {
        guard let reply = MediaDecodeReply(message.data) else { return nil }
        (self.reply, surface) = (reply, message.attachments.surfaces.first as? MacMediaSurface)
    }

    static let maximumReplyBytes = MediaDecodeReply.maximumBytes
    static func attachments(_ maximum: Int) -> IsolatedAttachmentCount { IsolatedAttachmentCount(surfaces: 0 ... maximum) }
    static func count(in message: IsolatedMessage) -> Int { message.attachments.surfaces.count }

    static func buffer(_ surface: MacMediaSurface, color: MediaPlaneBuffer.Color, chromaLeft: Bool, lease: @autoclosure () -> AnyObject) -> MacMediaPixelBuffer? {
        MacMediaFrames.videoBuffer(surface, matrix: color.matrix, primaries: color.primaries, transfer: color.transfer, chromaLeft: chromaLeft, lease: lease())
    }

    static func picture(_ surface: MacMediaSurface, colorSpace: Int64, sourceSize: CGSize, maximumSize: CGSize) -> MacMediaPixelBuffer? {
        MacMediaFrames.pictureBuffer(surface, colorSpace: colorSpace, sourceSize: sourceSize, maximumSize: maximumSize)
    }
}
#endif

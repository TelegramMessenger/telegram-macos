#if canImport(MacVideoPixels)
import Foundation
import IsolatedBulk
import MacVideoPixels
import PlatformServices

public typealias MediaDecodeSurface = PlatformFrameSurface

struct MediaDecodeFrames {
    let reply: MediaDecodeReply
    let surface: MediaDecodeSurface?

    init?(_ message: IsolatedMessage) {
        guard let reply = MediaDecodeReply(message.data) else { return nil }
        (self.reply, surface) = (reply, message.attachments.surfaces.first as? MediaDecodeSurface)
    }

    func answers(_ kind: MediaDecodeCommand.Kind, surfaces: Int) -> Bool { reply.answers(kind, surfaces: surfaces) }

    static func accepts(_ kind: MediaDecodeCommand.Kind, _ request: Data) -> Bool { MediaDecodeCommand(kind, request) != nil }
    static func requestAttachments(_ kind: MediaDecodeCommand.Kind) -> IsolatedAttachmentCount { IsolatedAttachmentCount(files: kind.takesFile ? 1 : 0) }
    static let maximumReplyBytes = MediaDecodeReply.maximumBytes
    static func attachments(_ maximum: Int) -> IsolatedAttachmentCount { IsolatedAttachmentCount(surfaces: 0 ... maximum) }
    static func count(in message: IsolatedMessage) -> Int { message.attachments.surfaces.count }
    static func prewarm() { MacVideoPixels.prewarm() }

    static func pixels(_ surface: MediaDecodeSurface, color: MediaPlaneBuffer.Color, chromaLeft: Bool, lease: @autoclosure () -> AnyObject) -> PlatformVideoPixels? {
        guard let pixels = MediaDecodeLimits.pixels(surface),
              pixels.setColor(matrix: color.matrix, primaries: color.primaries, transfer: color.transfer, chromaLeft: chromaLeft) else { return nil }
        pixels.keepAlive(lease())
        return pixels
    }

    static func still(_ surface: MediaDecodeSurface, colorSpace: Int64, maximumSize: CGSize) -> PlatformImage? {
        guard surface.width <= Int(maximumSize.width), surface.height <= Int(maximumSize.height), surface.pixelFormat == MacVideoPixels.packedFormat else { return nil }
        return MediaDecodeLimits.pixels(surface)?.still(colorSpace: colorSpace)
    }

    static func image(_ pixels: PlatformVideoPixels, info: MediaDecodeInfo, maximumSize: CGSize, allowUpscaling: Bool) -> PlatformImage? {
        (pixels as? MacVideoPixels)?.image(transform: info.displayTransform, aspect: info.sampleAspectRatio, maximumSize: maximumSize, allowUpscaling: allowUpscaling)
    }
}

extension MediaDecodeInfo {
    public var displayTransform: CGAffineTransform {
        guard let matrix = displayMatrix else { return CGAffineTransform(rotationAngle: rotationRadians) }
        return CGAffineTransform(a: matrix.a, b: matrix.b, c: matrix.c, d: matrix.d, tx: matrix.tx, ty: matrix.ty)
    }
}

extension MediaDecodeLimits {
    public static func validSurface(_ surface: PlatformFrameSurface) -> Bool {
        guard validDimensions(width: surface.width, height: surface.height), surface.allocationSize > 0, surface.allocationSize <= maximumSurfaceBytes else { return false }
        switch surface.pixelFormat {
        case MacVideoPixels.packedFormat:
            guard surface.planeCount == 0, surface.bytesPerElement == 4, let plane = surface.planes(MediaDecodePlane.init)?.first,
                  validPlane(width: plane.width, height: plane.height, bytesPerRow: plane.bytesPerRow, bytesPerElement: 4, offset: plane.offset, allocationSize: surface.allocationSize) else { return false }
        case let format where MacVideoPixels.planarFormats.contains(format):
            let alpha = format == MacVideoPixels.alphaPlanarFormat
            let elementBytes = surface.pixelFormat == 0x78343230 || surface.pixelFormat == 0x78663230 ? 2 : 1
            guard surface.planeCount == (alpha ? 3 : 2), let planes = surface.planes(MediaDecodePlane.init),
                  validPlanes(planes, width: surface.width, height: surface.height, alpha: alpha, bytesPerSample: elementBytes, allocationSize: surface.allocationSize) else { return false }
        default:
            return false
        }
        return true
    }

    public static func pixels(_ surface: PlatformFrameSurface) -> MacVideoPixels? {
        validSurface(surface) ? MacVideoPixels(surface: surface) : nil
    }
}
#endif

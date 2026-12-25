#if canImport(CoreGraphics)
import Foundation
import IsolatedBulk
import MacPixels
import PlatformServices

struct ImageDecodeAttachments {
    var surface: PlatformFrameSurface?
    private var carried: IsolatedBulkMessage?

    static func read(_ message: IsolatedMessage) -> (Data, Self)? {
        guard let parts = IsolatedBulkMessage(message),
              ImageDecodeLimits.validReplyPayload(byteCount: parts.count, hasSurface: parts.surface != nil) else { return nil }
        var attachments = Self()
        attachments.surface = parts.surface
        attachments.carried = parts.count > 0 ? parts : nil
        return (parts.head, attachments)
    }

    var count: Int? { carried?.count }
    func copyPixels() -> Data? { carried?.copyBytes() }

    func message(head: Data, pixels: Data?) -> IsolatedMessage {
        IsolatedMessage(head: head, bulk: pixels ?? Data(), surface: surface)
    }
}

extension ImageDecodeReply {
    public var surface: PlatformFrameSurface? {
        get { attachments.surface }
        set { attachments.surface = newValue }
    }

    var hasPixels: Bool { surface != nil || pixelCount != nil }
    var hasOneCarrier: Bool { surface == nil || pixelCount == nil }

    func raster(_ layout: ImageDecodeLayout, colorSpace: PlatformColorSpace) -> PlatformImage? {
        var raster: PlatformImage?
        if let surface {
            surface.removeAllAttachments()
            raster = ImageDecodeLimits.image(surface: surface, colorSpace: colorSpace, opaque: opaque)
        } else {
            raster = carriedRaster(layout, colorSpace: colorSpace)
        }
        return raster?.cgImage == nil ? nil : raster
    }
}

extension ImageDecodeRequest {
    static func source(of parts: IsolatedBulkMessage) -> Data? { parts.readOnlyBytes() }
    static func hasOnlyBytes(_ parts: IsolatedBulkMessage) -> Bool { parts.surface == nil }
}

extension ImageDecodeLimits {
    static let maximumCarriedBytes = maximumOutputBytes
    static let surfaceAttachments = IsolatedAttachmentCount(surfaces: 1)
    static func alignedRow(_ bytes: Int) -> Int { XPCFrameSurface.alignedRow(bytes: bytes) }
    static func acceptsProfile(_ profile: Data) -> Bool { MacColorSpaces.isRGB(.profile(profile)) }

    public static func validSurface(_ surface: PlatformFrameSurface) -> Bool {
        validSurface(width: surface.width, height: surface.height, pixelFormat: surface.pixelFormat,
                     bytesPerElement: surface.bytesPerElement, planeCount: surface.planeCount,
                     rowBytes: surface.bytesPerRow, allocationSize: surface.allocationSize)
    }

    public static func image(surface: PlatformFrameSurface, colorSpace: PlatformColorSpace = .sRGB, opaque: Bool = false) -> PlatformImage? {
        guard validSurface(surface), let pixels = surface.readOnlyBytes(count: surface.bytesPerRow * surface.height) else { return nil }
        return PlatformImage(data: pixels, layout: PlatformPixelLayout(width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, format: .bgra8, isOpaque: opaque, colorSpace: colorSpace))
    }
}
#endif

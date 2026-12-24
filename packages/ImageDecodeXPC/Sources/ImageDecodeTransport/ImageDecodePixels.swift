#if canImport(CoreGraphics)
import BoundedMemory
import Foundation
import IOSurface
import IsolatedBulk
import MacPixels
import PlatformServices

struct ImageDecodeAttachments {
    var surface: IOSurface?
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
    public var surface: IOSurface? {
        get { attachments.surface }
        set { attachments.surface = newValue }
    }

    var hasPixels: Bool { surface != nil || pixelCount != nil }
    var hasOneCarrier: Bool { surface == nil || pixelCount == nil }

    func raster(_ layout: ImageDecodeLayout, colorSpace: PlatformColorSpace) -> PlatformImage? {
        var raster: PlatformImage?
        if let surface {
            IOSurfaceRemoveAllValues(surface)
            raster = ImageDecodeLimits.image(surface: surface, colorSpace: colorSpace, opaque: opaque)
        } else {
            raster = carriedRaster(layout, colorSpace: colorSpace)
        }
        return raster?.cgImage == nil ? nil : raster
    }
}

extension ImageDecodeRequest {
    static func source(of parts: IsolatedBulkMessage) -> Data? {
        parts.carrier.map { BMSurfaceCreateReadOnlyBytes($0, parts.count) as Data? } ?? parts.copyBytes()
    }

    static func hasOnlyBytes(_ parts: IsolatedBulkMessage) -> Bool { parts.surface == nil }
}

extension ImageDecodeLimits {
    static func alignedRow(_ bytes: Int) -> Int { IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, bytes) }
    static func acceptsProfile(_ profile: Data) -> Bool { MacColorSpaces.isRGB(.profile(profile)) }

    public static func validSurface(_ surface: IOSurface) -> Bool {
        validSurface(width: surface.width, height: surface.height, pixelFormat: surface.pixelFormat,
                     bytesPerElement: surface.bytesPerElement, planeCount: surface.planeCount,
                     rowBytes: surface.bytesPerRow, allocationSize: surface.allocationSize)
    }

    public static func image(surface: IOSurface, colorSpace: PlatformColorSpace = .sRGB, opaque: Bool = false) -> PlatformImage? {
        guard validSurface(surface), let pixels = BMSurfaceCreateReadOnlyBytes(surface, surface.bytesPerRow * surface.height) else { return nil }
        return PlatformImage(data: pixels as Data, layout: PlatformPixelLayout(width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, format: .bgra8, isOpaque: opaque, colorSpace: colorSpace))
    }
}
#endif

import Foundation
#if canImport(CoreGraphics)
import IsolatedBulk
import MacPixels
#endif
import PlatformServices

struct ImageDecodeAttachments {
    var surface: PlatformFrameSurface?
    private var carried: IsolatedBulkMessage?

    static func read(_ message: IsolatedMessage) -> (Data, Self)? {
        guard let parts = IsolatedBulkMessage(message) else { return nil }
        var attachments = Self()
        #if canImport(CoreGraphics)
        attachments.surface = parts.surface
        #endif
        guard ImageDecodeLimits.validReplyPayload(byteCount: parts.count, hasSurface: attachments.surface != nil) else { return nil }
        attachments.carried = parts.count > 0 ? parts : nil
        return (parts.head, attachments)
    }

    var count: Int? { carried?.count }
    func copyPixels() -> Data? { carried?.copyBytes() }

    func message(head: Data, pixels: Data?) -> IsolatedMessage {
        #if canImport(CoreGraphics)
        return IsolatedMessage(head: head, bulk: pixels ?? Data(), surface: surface)
        #else
        return IsolatedMessage(head: head, bulk: pixels ?? Data())
        #endif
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
        #if canImport(CoreGraphics)
        var raster: PlatformImage?
        if let surface {
            surface.removeAllAttachments()
            raster = ImageDecodeLimits.image(surface: surface, colorSpace: colorSpace, opaque: opaque)
        } else {
            raster = carriedRaster(layout, colorSpace: colorSpace)
        }
        return raster?.cgImage == nil ? nil : raster
        #else
        return carriedRaster(layout, colorSpace: colorSpace)
        #endif
    }
}

extension ImageDecodeRequest {
    static func source(of parts: IsolatedBulkMessage) -> Data? {
        #if canImport(CoreGraphics)
        return parts.readOnlyBytes()
        #else
        return parts.copyBytes()
        #endif
    }

    static func hasOnlyBytes(_ parts: IsolatedBulkMessage) -> Bool {
        #if canImport(CoreGraphics)
        return parts.surface == nil
        #else
        return true
        #endif
    }
}

extension ImageDecodeLimits {
    #if canImport(CoreGraphics)
    static let maximumCarriedBytes = maximumOutputBytes
    static let surfaceAttachments = IsolatedAttachmentCount(surfaces: 1)
    #else
    static let maximumCarriedBytes = IsolatedInlineBulk.maximumBytes
    static let surfaceAttachments = IsolatedAttachmentCount.none
    #endif

    static func alignedRow(_ bytes: Int) -> Int {
        #if canImport(CoreGraphics)
        return XPCFrameSurface.alignedRow(bytes: bytes)
        #else
        return bytes
        #endif
    }

    static func acceptsProfile(_ profile: Data) -> Bool {
        #if canImport(CoreGraphics)
        return MacColorSpaces.isRGB(.profile(profile))
        #else
        return profile == PlatformColorSpace.sRGB.portableProfile || profile == PlatformColorSpace.displayP3.portableProfile
        #endif
    }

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

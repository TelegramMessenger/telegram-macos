#if canImport(IsolatedBulk)
import BoundedMemory
import Foundation
import IsolatedBulk
import MacPixels
import PlatformServices

typealias ImageDecodeBulkMessage = IsolatedBulkMessage

struct ImageDecodeAttachments {
    var surface: SurfaceBytes.Buffer?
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
    public var surface: SurfaceBytes.Buffer? {
        get { attachments.surface }
        set { attachments.surface = newValue }
    }

    var hasPixels: Bool { surface != nil || pixelCount != nil }
    var hasOneCarrier: Bool { surface == nil || pixelCount == nil }

    func hasValidSurface(bytesPerPixel: Int, maximumPixelSize: Int) -> Bool {
        guard let surface else { return true }
        let metrics = SurfaceBytes.metrics(of: surface)
        return bytesPerPixel == 4 && ImageDecodeLimits.validSurface(surface) && metrics.width <= maximumPixelSize && metrics.height <= maximumPixelSize
    }

    func raster(_ layout: ImageDecodeLayout, colorSpace: PlatformColorSpace) -> PlatformImage? {
        var raster: PlatformImage?
        if let surface {
            SurfaceBytes.removeAllValues(surface)
            raster = ImageDecodeLimits.image(surface: surface, colorSpace: colorSpace, opaque: opaque)
        } else {
            raster = carriedRaster(layout, colorSpace: colorSpace)
        }
        return raster?.cgImage == nil ? nil : raster
    }
}

extension ImageDecodeRequest {
    static func source(of parts: ImageDecodeBulkMessage) -> Data? {
        parts.carrier.map { SurfaceBytes.readOnlyBytes($0, count: parts.count) } ?? parts.copyBytes()
    }

    static func hasOnlyBytes(_ parts: ImageDecodeBulkMessage) -> Bool { parts.surface == nil }
    static func bulkMessage(head: Data, bulk: Data) -> IsolatedMessage { IsolatedMessage(head: head, bulk: bulk) }
}

extension ImageDecodeLimits {
    static let maximumCarriedBytes = maximumOutputBytes
    static let surfaceAttachments = IsolatedAttachmentCount(surfaces: 1)
    static func alignedRow(_ bytes: Int) -> Int { SurfaceBytes.alignedRow(bytes) }
    static func acceptsProfile(_ profile: Data) -> Bool { MacColorSpaces.isRGB(.profile(profile)) }

    public static func validSurface(_ surface: SurfaceBytes.Buffer) -> Bool {
        let metrics = SurfaceBytes.metrics(of: surface)
        return validSurface(width: metrics.width, height: metrics.height, pixelFormat: metrics.pixelFormat,
                            bytesPerElement: metrics.bytesPerElement, planeCount: metrics.planeCount,
                            rowBytes: metrics.bytesPerRow, allocationSize: metrics.allocationSize)
    }

    public static func image(surface: SurfaceBytes.Buffer, colorSpace: PlatformColorSpace = .sRGB, opaque: Bool = false) -> PlatformImage? {
        let metrics = SurfaceBytes.metrics(of: surface)
        guard validSurface(surface), let pixels = SurfaceBytes.readOnlyBytes(surface, count: metrics.bytesPerRow * metrics.height) else { return nil }
        return PlatformImage(data: pixels, layout: PlatformPixelLayout(width: metrics.width, height: metrics.height, bytesPerRow: metrics.bytesPerRow, format: .bgra8, isOpaque: opaque, colorSpace: colorSpace))
    }
}
#endif

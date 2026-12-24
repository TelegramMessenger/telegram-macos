import BoundedMemory
import CoreVideo
import Foundation
import IOSurface
import IsolatedBulk
import MacPixels
import MacVideoNative
import PlatformRasterMac
import PlatformServices

public final class MacVideoPixels: PlatformVideoPixels {
    public static let packedFormat = kCVPixelFormatType_32BGRA
    public static let videoRangeFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    public static let alphaPlanarFormat: OSType = 0x76306138
    public static let planarFormats: Set<OSType> = [videoRangeFormat, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, alphaPlanarFormat, 0x78343230, 0x78663230]
    static let maximumBytes = 128 * 1024 * 1024
    private static let maximumPixels = 4096 * 4096

    public let buffer: CVPixelBuffer
    public var width: Int { CVPixelBufferGetWidth(buffer) }
    public var height: Int { CVPixelBufferGetHeight(buffer) }
    public var pixelFormat: OSType { CVPixelBufferGetPixelFormatType(buffer) }
    public var surface: (frame: PlatformFrameSurface, identifier: UInt32)? {
        CVPixelBufferGetIOSurface(buffer).map { ($0.takeUnretainedValue() as IOSurface, IOSurfaceGetID($0.takeUnretainedValue())) }
    }

    public init(_ buffer: CVPixelBuffer) { self.buffer = buffer }

    public init?(surface: PlatformFrameSurface) {
        surface.removeAllAttachments()
        guard let surface = surface as? IOSurface, let buffer = SurfaceBytes.pixelBuffer(surface) else { return nil }
        self.buffer = buffer
    }

    public func keepAlive(_ owner: AnyObject) {
        CVBufferSetAttachment(buffer, "org.telegram.MediaDecode.lease" as CFString, owner, .shouldNotPropagate)
    }

    public func setColor(matrix: Int64, primaries: Int64, transfer: Int64, chromaLeft: Bool) -> Bool {
        MacVideoColor.attach(matrix: matrix, primaries: primaries, transfer: transfer, chromaLeft: chromaLeft, to: buffer)
    }

    public func still(colorSpace: Int64) -> PlatformImage? {
        guard let space = MacVideoImages.thumbnailColorSpace(colorSpace) else { return nil }
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, space, .shouldPropagate)
        return MacVideoImages.thumbnailImage(buffer).map { PlatformImage($0) }
    }

    public func image(transform: CGAffineTransform, aspect: Double, maximumSize: CGSize, allowUpscaling: Bool) -> PlatformImage? {
        MacVideoImages.image(buffer, transform: transform, aspect: aspect, maximumSize: maximumSize, allowUpscaling: allowUpscaling).map { PlatformImage($0) }
    }

    public func bgra(width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool) -> Data? {
        Self.webm(buffer, width: width, height: height, bytesPerRow: bytesPerRow, unpremultiply: unpremultiply)
    }

    public static func webm(_ buffer: CVPixelBuffer, width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool, softwareVP9: Bool = false) -> Data? {
        guard accepts(width: width, height: height), bytesPerRow >= width * 4, bytesPerRow <= maximumBytes / height,
              accepts(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)),
              let pixels = MVPixelBufferCreateWebM(buffer, width, height, bytesPerRow, unpremultiply, softwareVP9) else { return nil }
        return pixels as Data
    }

    private static func accepts(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= 8192 && height <= 8192 && width <= maximumPixels / height
    }

    static func fits(width: Int, height: Int, bytesPerRow: Int, size: Int) -> Bool {
        width > 0 && height > 0 && width <= 8192 && height <= 8192 && size <= maximumBytes && bytesPerRow >= width * 4 && bytesPerRow <= size / height
    }

    private static let warmed: Void = {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer, let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue(), let mapped = MacVideoPixels(surface: surface as IOSurface) else { return }
        _ = mapped.bgra(width: 16, height: 16, bytesPerRow: 64, unpremultiply: true)
    }()

    public static func prewarm() { _ = warmed }
}

public extension PlatformVideoPixels {
    var native: CVPixelBuffer? { (self as? MacVideoPixels)?.buffer }
}

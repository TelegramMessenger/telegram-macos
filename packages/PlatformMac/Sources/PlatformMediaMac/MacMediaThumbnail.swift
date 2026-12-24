import AssetBytes
import BoundedMemory
import CoreGraphics
import CoreVideo
import Foundation
import IOSurface
import PlatformRasterMac

public enum MacMediaThumbnail {
    public static func outputColorSpace(_ source: MacMediaColorSpace?) -> MacMediaColorSpace {
        if let source, MacMediaImages.thumbnailColorSpaceID(source) != nil { return source }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }

    public static func surface(_ image: MacMediaImage, colorSpace: MacMediaColorSpace) -> MacMediaSurface? {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        guard image.width > 0, image.height > 0, image.width <= MacMediaFrames.maximumPictureSide, image.height <= MacMediaFrames.maximumPictureSide,
              CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue(),
              let context = SurfaceBytes.context(surface, width: image.width, height: image.height, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: colorSpace, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return surface
    }

    public static func renderFirstFrame(buffer: MacMediaPixelBuffer, transformA: Double, transformB: Double, transformC: Double, transformD: Double, transformTX: Double, transformTY: Double, aspect: Double, maximumSize: CGSize) -> (surface: MacMediaSurface, colorSpace: MacMediaColorSpace, colorSpaceID: Int64, sourceSize: CGSize)? {
        let transform = CGAffineTransform(a: transformA, b: transformB, c: transformC, d: transformD, tx: transformTX, ty: transformTY)
        guard let image = MacMediaImages.firstFrameImage(buffer, transform: transform, aspect: aspect, maximumSize: maximumSize, makeTransfer: { MacVideoTransfer()?.transfer }) else { return nil }
        let outputSpace = outputColorSpace(image.colorSpace)
        let bounds = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)).applying(CGAffineTransform(scaleX: aspect, y: 1).concatenating(transform))
        guard let sourceSize = MacMediaImages.validatedSourceSize(bounds.size),
              let surface = surface(image, colorSpace: outputSpace) else { return nil }
        return (surface, outputSpace, MacMediaImages.thumbnailColorSpaceID(outputSpace) ?? -1, sourceSize)
    }
}

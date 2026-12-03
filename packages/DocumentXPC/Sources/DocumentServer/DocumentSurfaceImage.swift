import CoreGraphics
import CoreVideo
import IOSurface
import DocumentXPC

enum DocumentSurfaceImage {
    @available(macOS 10.15, *)
    static func makePixelBuffer(_ surface: IOSurface) -> CVPixelBuffer? {
        guard DocumentLimits.validSurface(surface), surface.pixelFormat == kCVPixelFormatType_32RGBA || surface.pixelFormat == kCVPixelFormatType_32BGRA else { return nil }
        var result: Unmanaged<CVPixelBuffer>?
        let status = CVPixelBufferCreateWithIOSurface(kCFAllocatorDefault, surface, nil, &result)
        guard let buffer = result?.takeRetainedValue(), status == kCVReturnSuccess,
              CVPixelBufferGetWidth(buffer) == surface.width, CVPixelBufferGetHeight(buffer) == surface.height,
              CVPixelBufferGetBytesPerRow(buffer) == surface.bytesPerRow, CVPixelBufferGetPixelFormatType(buffer) == surface.pixelFormat else { return nil }
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, CGColorSpaceCreateDeviceRGB(), .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_PremultipliedAlpha, .shouldPropagate)
        return buffer
    }

    static func make(_ surface: IOSurface) -> CGImage? {
        guard DocumentLimits.validSurface(surface) else { return nil }
        return make(owner: surface, bytes: surface.baseAddress, width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, allocationSize: surface.allocationSize, bgra: surface.pixelFormat == 0x42475241)
    }

    static func make(_ surface: IOSurface, colorSpace: CGColorSpace) -> CGImage? {
        guard DocumentLimits.validSurface(surface) else { return nil }
        return make(owner: surface, bytes: surface.baseAddress, width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, allocationSize: surface.allocationSize, bgra: surface.pixelFormat == 0x42475241, colorSpace: colorSpace)
    }

    static func make(owner: AnyObject, bytes: UnsafeRawPointer, width: Int, height: Int, bytesPerRow: Int, allocationSize: Int, bgra: Bool = false, colorSpace: CGColorSpace = CGColorSpaceCreateDeviceRGB()) -> CGImage? {
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: bytesPerRow), allocationSize >= bytesPerRow * height, allocationSize <= DocumentLimits.maximumPixelBytes else { return nil }
        let retained = Unmanaged.passRetained(owner)
        guard let provider = CGDataProvider(dataInfo: retained.toOpaque(), data: bytes, size: bytesPerRow * height, releaseData: { info, _, _ in
            if let info { Unmanaged<AnyObject>.fromOpaque(info).release() }
        }) else { retained.release(); return nil }
        let info = bgra ? CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

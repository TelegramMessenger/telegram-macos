import Foundation
import CoreGraphics
import CoreVideo
import IOSurface
import DocumentXPC
import BoundedMemory

enum DocumentSurfaceImage {
    @available(macOS 10.15, *)
    static func makePixelBuffer(_ surface: IOSurface) -> CVPixelBuffer? {
        guard DocumentLimits.validSurface(surface), surface.pixelFormat == kCVPixelFormatType_32RGBA || surface.pixelFormat == kCVPixelFormatType_32BGRA else { return nil }
        guard let buffer = SurfaceBytes.pixelBuffer(surface),
              CVPixelBufferGetWidth(buffer) == surface.width, CVPixelBufferGetHeight(buffer) == surface.height,
              CVPixelBufferGetBytesPerRow(buffer) == surface.bytesPerRow, CVPixelBufferGetPixelFormatType(buffer) == surface.pixelFormat else { return nil }
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, CGColorSpaceCreateDeviceRGB(), .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_PremultipliedAlpha, .shouldPropagate)
        return buffer
    }

    static func make(_ surface: IOSurface, colorSpace: CGColorSpace = CGColorSpaceCreateDeviceRGB()) -> CGImage? {
        guard DocumentLimits.validSurface(surface), let provider = SurfaceBytes.dataProvider(surface, count: surface.bytesPerRow * surface.height) else { return nil }
        return make(provider: provider, width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, bgra: surface.pixelFormat == 0x42475241, colorSpace: colorSpace)
    }

    static func make(pixels: NSData, offset: Int = 0, width: Int, height: Int, bytesPerRow: Int, bgra: Bool = false, colorSpace: CGColorSpace = CGColorSpaceCreateDeviceRGB()) -> CGImage? {
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: bytesPerRow),
              offset >= 0, offset <= pixels.length, bytesPerRow * height <= pixels.length - offset else { return nil }
        let data = Data(referencing: pixels)
        guard let provider = CGDataProvider(data: data[offset ..< offset + bytesPerRow * height] as CFData) else { return nil }
        return make(provider: provider, width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra, colorSpace: colorSpace)
    }

    private static func make(provider: CGDataProvider, width: Int, height: Int, bytesPerRow: Int, bgra: Bool, colorSpace: CGColorSpace) -> CGImage? {
        let info = bgra ? CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

enum DocumentPixelSource {
    case surface(IOSurface, colorSpace: CGColorSpace? = nil)
    case mapped(NSData, offset: Int, width: Int, height: Int, bytesPerRow: Int, bgra: Bool)

    func snapshot() -> DocumentPixelSource? {
        guard case let .mapped(pixels, offset, width, height, bytesPerRow, bgra) = self else { return self }
        guard DocumentRecognitionPixels.valid(pixels, offset: offset, width: width, height: height, bytesPerRow: bytesPerRow) else { return nil }
        return .mapped(pixels.copy() as! NSData, offset: offset, width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra)
    }

    func makeImage() -> CGImage? {
        switch self {
        case let .surface(surface, colorSpace):
            return DocumentSurfaceImage.make(surface, colorSpace: colorSpace ?? CGColorSpaceCreateDeviceRGB())
        case let .mapped(pixels, offset, width, height, bytesPerRow, bgra):
            return DocumentSurfaceImage.make(pixels: pixels, offset: offset, width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra)
        }
    }

    @available(macOS 10.15, *)
    func makePixelBuffer() -> CVPixelBuffer? {
        switch self {
        case let .surface(surface, _):
            return DocumentSurfaceImage.makePixelBuffer(surface)
        case let .mapped(pixels, offset, width, height, bytesPerRow, bgra):
            guard let surface = DocumentLimits.makeSurface(width: width, height: height, clear: false, bgra: bgra),
                  DocumentReceivedPDFWire.initializePixels(source: pixels, offset: offset, sourceRow: bytesPerRow, surface: surface, activeRow: width * 4) else { return nil }
            return DocumentSurfaceImage.makePixelBuffer(surface)
        }
    }
}

import Foundation
import DocumentXPC
import BoundedMemory
import PlatformDocumentMac
import PlatformRasterMac

enum DocumentSurfaceImage {
    @available(macOS 10.15, *)
    static func makePixelBuffer(_ surface: DocumentSurface) -> MacDocumentPixelBuffer? {
        guard DocumentLimits.validSurface(surface) else { return nil }
        return MacDocumentReader.makePixelBuffer(surface)
    }

    static func make(_ surface: DocumentSurface, colorSpace: DocumentColorSpace = MacRaster.deviceRGBColorSpace) -> DocumentPixelImage? {
        guard DocumentLimits.validSurface(surface), let provider = SurfaceBytes.dataProvider(surface, count: surface.bytesPerRow * surface.height) else { return nil }
        return make(provider: provider, width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, bgra: surface.pixelFormat == 0x42475241, colorSpace: colorSpace)
    }

    static func make(pixels: NSData, offset: Int = 0, width: Int, height: Int, bytesPerRow: Int, bgra: Bool = false, colorSpace: DocumentColorSpace = MacRaster.deviceRGBColorSpace) -> DocumentPixelImage? {
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: bytesPerRow),
              offset >= 0, offset <= pixels.length, bytesPerRow * height <= pixels.length - offset else { return nil }
        let data = Data(referencing: pixels)
        guard let provider = CGDataProvider(data: data[offset ..< offset + bytesPerRow * height] as CFData) else { return nil }
        return make(provider: provider, width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra, colorSpace: colorSpace)
    }

    private static func make(provider: CGDataProvider, width: Int, height: Int, bytesPerRow: Int, bgra: Bool, colorSpace: DocumentColorSpace) -> DocumentPixelImage? {
        let info = bgra ? MacRasterLayout.bgra.info : CGImageAlphaInfo.premultipliedLast.rawValue
        return MacRaster.makeImage(width: width, height: height, bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: info, provider: provider)
    }
}

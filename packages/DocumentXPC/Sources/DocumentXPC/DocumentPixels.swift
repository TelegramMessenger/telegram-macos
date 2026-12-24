#if canImport(CoreGraphics)
import BoundedMemory
import DocumentRecords
import Foundation
import IsolatedBulk
import PlatformRasterMac
import PlatformServices

public typealias DocumentPixelImage = MacRasterImage
public typealias DocumentColorSpace = MacRasterColorSpace
public typealias DocumentSurface = MacRasterSurface
typealias DocumentBulkMessage = IsolatedBulkMessage

extension DocumentLimits {
    static let pageSize = NSPageSize()
    static func alignedRow(width: Int) -> Int { MacRaster.alignedSurfaceRow(bytes: width * 4) }

    public static func makeSurface(width: Int, height: Int, clear: Bool = true, bgra: Bool = false) -> DocumentSurface? {
        guard width > 0, width <= 8192 else { return nil }
        let row = alignedRow(width: width)
        guard validPixels(width: width, height: height, bytesPerRow: row),
              let result = MacRaster.makeSurface(width: width, height: height, bytesPerElement: 4, bytesPerRow: row, pixelFormat: bgra ? 0x42475241 : 0x52474241),
              validSurface(result) else { return nil }
        if clear, !SurfaceBytes.zero(result) { return nil }
        return result
    }

    static func layout(of surface: DocumentSurface) -> MacRasterLayout { surface.pixelFormat == 0x42475241 ? .bgra : .rgba }

    public static func image(_ surface: DocumentSurface, colorSpace: DocumentColorSpace) -> DocumentPixelImage? {
        guard validSurface(surface) else { return nil }
        guard let data = SurfaceBytes.copy(surface, offset: 0, count: surface.bytesPerRow * surface.height), let provider = CGDataProvider(data: data as CFData) else { return nil }
        return MacRaster.makeImage(width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, space: colorSpace, bitmapInfo: layout(of: surface).info, provider: provider)
    }
}

extension DocumentClient {
    static func surface(_ image: DocumentPixelImage, space: DocumentColorSpace) -> DocumentSurface? {
        DocumentLimits.makeSurface(width: image.width, height: image.height, clear: false, bgra: usesBGRA(image)).flatMap {
            SurfaceBytes.draw(image, in: $0, space: space, DocumentLimits.layout(of: $0)) ? $0 : nil
        }
    }

    private static func usesBGRA(_ image: DocumentPixelImage) -> Bool {
        image.bitmapInfo.intersection(.byteOrderMask) == .byteOrder32Little && (image.alphaInfo == .premultipliedFirst || image.alphaInfo == .noneSkipFirst)
    }
}

extension DocumentDigest {
    static func strips(of image: DocumentPixelImage, rows: Int, _ visit: (Data) -> Void) -> Bool {
        image.visitStrips(of: rows, in: MacRaster.deviceRGBColorSpace) {
            visit($0 as Data)
            return true
        }
    }
}
#endif

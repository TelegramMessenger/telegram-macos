#if canImport(CoreGraphics)
import BoundedMemory
import DocumentRecords
import Foundation
import IOSurface
import IsolatedBulk
import PlatformRasterMac
import PlatformServices

public typealias DocumentPixelImage = CGImage
public typealias DocumentColorSpace = CGColorSpace
public typealias DocumentSurface = IOSurface
typealias DocumentBulkMessage = IsolatedBulkMessage

extension DocumentLimits {
    static let pageSize = NSPageSize()
    static func alignedRow(width: Int) -> Int { IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4) }

    public static func makeSurface(width: Int, height: Int, clear: Bool = true, bgra: Bool = false) -> IOSurface? {
        guard width > 0, width <= 8192 else { return nil }
        let row = alignedRow(width: width)
        guard validPixels(width: width, height: height, bytesPerRow: row), let result = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .bytesPerRow: row, .pixelFormat: bgra ? 0x42475241 : 0x52474241]), validSurface(result) else { return nil }
        if clear, !SurfaceBytes.zero(result) { return nil }
        return result
    }

    static func layout(of surface: IOSurface) -> MacRasterLayout { surface.pixelFormat == 0x42475241 ? .bgra : .rgba }

    public static func image(_ surface: IOSurface, colorSpace: CGColorSpace) -> CGImage? {
        guard validSurface(surface) else { return nil }
        guard let data = SurfaceBytes.copy(surface, offset: 0, count: surface.bytesPerRow * surface.height), let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: surface.width, height: surface.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: surface.bytesPerRow, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: layout(of: surface).info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

extension DocumentClient {
    static func surface(_ image: CGImage, space: CGColorSpace) -> IOSurface? {
        DocumentLimits.makeSurface(width: image.width, height: image.height, clear: false, bgra: usesBGRA(image)).flatMap {
            SurfaceBytes.draw(image, in: $0, space: space, DocumentLimits.layout(of: $0)) ? $0 : nil
        }
    }

    private static func usesBGRA(_ image: CGImage) -> Bool {
        image.bitmapInfo.intersection(.byteOrderMask) == .byteOrder32Little && (image.alphaInfo == .premultipliedFirst || image.alphaInfo == .noneSkipFirst)
    }
}

extension DocumentDigest {
    static func strips(of image: CGImage, rows: Int, _ visit: (Data) -> Void) -> Bool {
        image.visitStrips(of: rows, in: CGColorSpaceCreateDeviceRGB()) {
            visit($0 as Data)
            return true
        }
    }
}
#endif

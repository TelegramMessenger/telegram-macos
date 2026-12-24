#if canImport(CoreGraphics)
import BoundedMemory
import DocumentRecords
import Foundation
import IsolatedBulk
import MacPixels
import PlatformRasterMac
import PlatformServices

public typealias DocumentSurface = SurfaceBytes.Buffer
typealias DocumentBulkMessage = IsolatedBulkMessage

extension DocumentLimits {
    static let pageSize = NSPageSize()
    static let maximumCarriedBytes = Int.max
    static let requestAttachments = IsolatedAttachmentCount(surfaces: 0 ... 2)
    static let replyAttachments = IsolatedAttachmentCount(surfaces: 1)
    static func alignedRow(width: Int) -> Int { SurfaceBytes.alignedRow(bytes: width * 4) }

    public static func makeSurface(width: Int, height: Int, clear: Bool = true, bgra: Bool = false) -> DocumentSurface? {
        guard width > 0, width <= 8192 else { return nil }
        let row = alignedRow(width: width)
        guard validPixels(width: width, height: height, bytesPerRow: row), let result = SurfaceBytes.make(width: width, height: height, bytesPerElement: 4, bytesPerRow: row, pixelFormat: bgra ? 0x42475241 : 0x52474241), validSurface(result) else { return nil }
        if clear, !SurfaceBytes.zero(result) { return nil }
        return result
    }

    public static func image(_ surface: DocumentSurface, colorSpace: PlatformColorSpace = .sRGB) -> PlatformImage? {
        guard validSurface(surface), let data = SurfaceBytes.copy(surface, offset: 0, count: surface.bytesPerRow * surface.height) else { return nil }
        return PlatformImage(data: data, layout: PlatformPixelLayout(width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, format: surface.pixelFormat == 0x42475241 ? .bgra8 : .rgba8, colorSpace: colorSpace))
    }
}

extension DocumentClient {
    static func surface(_ image: PlatformImage, space: PlatformColorSpace) -> DocumentSurface? {
        DocumentLimits.makeSurface(width: image.width, height: image.height, clear: false, bgra: image.isBGRA).flatMap { image.draw(in: $0, colorSpace: space) ? $0 : nil }
    }
}

extension DocumentDigest {
    static func strips(of image: PlatformImage, rows: Int, _ visit: (Data) -> Void) -> Bool {
        image.visitStrips(of: rows) {
            visit($0 as Data)
            return true
        }
    }
}

extension PlatformImage {
    var isDrawable: Bool { cgImage != nil }
}
#endif

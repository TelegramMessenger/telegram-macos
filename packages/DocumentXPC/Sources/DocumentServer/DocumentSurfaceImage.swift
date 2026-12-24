import Foundation
import DocumentXPC
import MacPixels
import PlatformServices

enum DocumentSurfaceImage {
    static func make(_ surface: DocumentSurface, colorSpace: PlatformColorSpace = .deviceRGB) -> PlatformImage? {
        guard DocumentLimits.validSurface(surface) else { return nil }
        return PlatformImage(surface: surface, colorSpace: colorSpace)
    }

    static func make(pixels: NSData, offset: Int = 0, width: Int, height: Int, bytesPerRow: Int, bgra: Bool = false, colorSpace: PlatformColorSpace = .deviceRGB) -> PlatformImage? {
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: bytesPerRow) else { return nil }
        return PlatformImage(pixels: pixels, offset: offset, width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra, colorSpace: colorSpace)
    }
}

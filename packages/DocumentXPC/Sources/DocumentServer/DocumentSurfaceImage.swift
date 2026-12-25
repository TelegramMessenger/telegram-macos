import DocumentXPC
import Foundation
import MacPixels
import PlatformServices

enum DocumentSurfaceImage {
    static func make(_ surface: DocumentSurface, colorSpace: PlatformColorSpace = .deviceRGB) -> PlatformImage? {
        DocumentLimits.pixelLayout(surface, colorSpace: colorSpace).flatMap { PlatformImage(surface: surface, layout: $0) }
    }
}

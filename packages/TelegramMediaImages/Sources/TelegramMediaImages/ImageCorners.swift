import PlatformServices
import LoomCore
import Foundation
import LoomUI

private struct CornerMask: Hashable {
    let radius: Int, right: Bool, bottom: Bool

    private static let masks = MemoryCache<CornerMask, LoomPixelImage>(maximumCount: 64)

    var image: LoomPixelImage {
        Self.masks.value(self) {
            let side = CGFloat(radius)
            var drawing = LoomPictureDrawing(size: CGSize(width: side, height: side))
            drawing.fillEllipse(CGRect(x: right ? -side : 0, y: bottom ? 0 : -side, width: side * 2, height: side * 2), blend: .copy)
            return drawing.image()!
        }
    }
}

extension LoomPictureDrawing {
    mutating func cutCorners(_ corners: LoomImageOptions) {
        for (radius, right, bottom) in [(corners.topLeft, false, false), (corners.topRight, true, false), (corners.bottomLeft, false, true), (corners.bottomRight, true, true)] where radius * scale >= 1 {
            let pixels = Int(radius * scale), side = CGFloat(pixels) / scale
            draw(CornerMask(radius: pixels, right: right, bottom: bottom).image,
                 in: CGRect(x: right ? CGFloat(pixelWidth - pixels) / scale : 0, y: bottom ? 0 : CGFloat(pixelHeight - pixels) / scale, width: side, height: side), blend: .destinationIn)
        }
    }
}

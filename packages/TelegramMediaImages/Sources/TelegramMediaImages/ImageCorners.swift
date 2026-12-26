import PlatformServices
import LoomCore
import Foundation
import LoomUI

private struct CornerMask: Hashable {
    let radius: Int, right: Bool, bottom: Bool, scale: CGFloat

    private static let masks = MemoryCache<CornerMask, LoomPixelImage>(maximumCount: 64)

    var image: LoomPixelImage {
        Self.masks.value(self) {
            let side = CGFloat(radius)
            var drawing = LoomPictureDrawing(size: CGSize(width: side, height: side), scale: scale)
            drawing.fillEllipse(CGRect(x: right ? -side : 0, y: bottom ? 0 : -side, width: side * 2, height: side * 2), blend: .copy)
            return drawing.image()!
        }
    }
}

extension LoomPictureDrawing {
    mutating func cutCorners(_ arguments: TransformImageArguments) {
        let corners = arguments.corners, bounds = arguments.drawingRect
        for (radius, right, bottom) in [(corners.topLeft, false, false), (corners.topRight, true, false), (corners.bottomLeft, false, true), (corners.bottomRight, true, true)] where radius > CGFloat.ulpOfOne {
            let image = CornerMask(radius: Int(radius), right: right, bottom: bottom, scale: scale).image
            let width = CGFloat(image.width) / scale, height = CGFloat(image.height) / scale
            let y = CGFloat(pixelHeight) / scale - (bottom ? bounds.maxY - radius : 0) - height
            draw(image, in: CGRect(x: right ? bounds.maxX - radius : 0, y: y, width: width, height: height), blend: .destinationIn)
        }
    }
}

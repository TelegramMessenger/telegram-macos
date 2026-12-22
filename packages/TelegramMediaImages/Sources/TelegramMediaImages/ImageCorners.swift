import Foundation; import CoreGraphics
import LoomUI; import PlatformServices

private struct CornerMask: Hashable {
    let radius: Int, right: Bool, bottom: Bool, scale: CGFloat

    private static let lock = NSLock()
    private static var masks: [CornerMask: CGImage] = [:]

    var image: CGImage {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        if let mask = Self.masks[self] { return mask }
        if Self.masks.count >= 64 { Self.masks.removeAll() }
        let side = CGFloat(radius)
        let context = CGContext.bitmap(size: CGSize(width: side, height: side), scale: scale, clear: true)
        context.setBlendMode(.copy)
        context.setFillColor(PlatformColor.black.cgColor)
        context.fillEllipse(in: CGRect(x: right ? -side : 0, y: bottom ? 0 : -side, width: side * 2, height: side * 2))
        let mask = context.makeImage()!
        Self.masks[self] = mask
        return mask
    }
}

public func addCorners(_ context: CGContext, arguments: TransformImageArguments, scale: CGFloat) {
    let corners = arguments.corners, bounds = arguments.drawingRect
    for (radius, right, bottom) in [(corners.topLeft, false, false), (corners.topRight, true, false), (corners.bottomLeft, false, true), (corners.bottomRight, true, true)] where radius > CGFloat.ulpOfOne {
        let image = CornerMask(radius: Int(radius), right: right, bottom: bottom, scale: scale).image
        let width = CGFloat(image.width) / context.scale, height = CGFloat(image.height) / context.scale
        let rect = CGRect(x: right ? bounds.maxX - radius : 0, y: context.size.height - (bottom ? bounds.maxY - radius : 0) - height, width: width, height: height)
        context.saveGState()
        context.clip(to: rect)
        context.setBlendMode(.destinationIn)
        context.draw(image, in: rect)
        context.restoreGState()
    }
}

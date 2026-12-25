#if !canImport(CoreGraphics)
import Colors
import Foundation
import LoomCore
import LoomUI
import PlatformServices

public func avatarShapeMask(size: CGSize, scale: CGFloat, bubble: Bool, cornerRadius: CGFloat) -> LoomPixelImage? {
    let side = LoomAvatarBubble.side
    let shape = bubble
        ? "<path transform=\"scale(\(size.width / side) \(size.height / side))\" d=\"\(LoomAvatarBubble.path)\"/>"
        : "<rect width=\"\(size.width)\" height=\"\(size.height)\" rx=\"\(min(cornerRadius, min(size.width, size.height) / 2))\"/>"
    return ThemeShapeMasks.shared.mask(shape, size: size, scale: scale)
}

public func renderEmptyPhoto(_ dimensions: CGSize, type: EmptyAvatartType, bubble: Bool, scale: CGFloat = System.backingScale) -> LoomPixelImage? {
    let scale = max(1, scale)
    var drawing = LoomPictureDrawing(size: dimensions, scale: scale, space: deviceColorSpace)
    func clip(_ radius: CGFloat?) {
        guard let mask = avatarShapeMask(size: dimensions, scale: scale, bubble: bubble, cornerRadius: radius ?? dimensions.height / 2) else { return }
        drawing.clip(to: drawing.bounds, mask: mask)
    }
    switch type {
    case let .peer(colors, letters, font, radius):
        clip(radius)
        guard let letters = avatarBackdropImage(size: dimensions, letters: letters, colors: (PlatformColor(colors.top), PlatformColor(colors.bottom)), scale: scale, fontSize: font.pointSize) else { return nil }
        drawing.draw(letters, in: drawing.bounds)
    case let .icon(colors, icon, box, radius):
        clip(radius)
        drawing.fillGradient([colors.bottom, colors.top], from: CGPoint(x: 0, y: dimensions.height * 0.2), to: CGPoint(x: 0, y: dimensions.height))
        let origin = CGPoint(x: floorToScreenPixels(scale, (dimensions.width - box.width) / 2), y: floorToScreenPixels(scale, (dimensions.height - box.height) / 2))
        drawing.draw(icon, in: CGRect(origin: origin, size: box))
    }
    return drawing.image()
}
#endif

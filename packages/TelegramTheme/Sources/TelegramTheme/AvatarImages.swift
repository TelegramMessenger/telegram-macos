import Colors
import Foundation
import LoomCore
import LoomUI
import PlatformServices

public extension LoomPictureDrawing {
    mutating func clipAvatar(to rect: CGRect, bubble: Bool, cornerRadius: CGFloat) {
        guard bubble else { return clip(to: rect, cornerRadius: cornerRadius) }
        let upright = transform
        mirror(vertically: true, about: CGPoint(x: rect.midX, y: rect.midY))
        clip(to: rect, path: LoomAvatarBubble.path.description, box: CGSize(width: LoomAvatarBubble.side, height: LoomAvatarBubble.side))
        transform = upright
    }
}

public func emptyAvatarImage(_ dimensions: CGSize, type: EmptyAvatartType, bubble: Bool, scale: CGFloat = System.backingScale) -> LoomPixelImage? {
    let scale = max(1, scale)
    var drawing = LoomPictureDrawing(size: dimensions, scale: scale, space: deviceColorSpace)
    let size = CGSize(width: CGFloat(drawing.pixelWidth) / scale, height: CGFloat(drawing.pixelHeight) / scale), bounds = size.bounds
    switch type {
    case let .peer(colors, _, _, radius), let .icon(colors, _, _, radius):
        drawing.clipAvatar(to: bounds, bubble: bubble, cornerRadius: radius ?? size.height / 2)
        drawing.fillGradient([colors.top, colors.bottom], locations: [1, 0.2], from: .zero, to: CGPoint(x: 0, y: size.height))
    }
    switch type {
    case let .peer(_, letters, font, _):
        drawing.drawCentered(LoomCoreTextBackend.Label(letters.prefix(2).joined(), font: font, color: .white), in: bounds)
    case let .icon(_, icon, box, _):
        let origin = CGPoint(x: floorToScreenPixels(scale, (dimensions.width - box.width) / 2), y: floorToScreenPixels(scale, (dimensions.height - box.height) / 2))
        drawing.draw(icon, in: CGRect(origin: origin, size: box))
    }
    return drawing.render()?.displayImage(content: true)
}

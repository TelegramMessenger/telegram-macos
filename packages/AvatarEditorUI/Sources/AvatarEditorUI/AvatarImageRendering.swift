import Foundation
import LoomCore
import TelegramTheme

func avatarBackgroundImage(_ colors: [Int], side: Int) -> LoomPixelImage? {
    avatarStillImage(["stops": .list(colors.map { .int($0) })], size: CGSize(width: side, height: side))
}

func avatarMonogramImage(_ text: String, size: CGFloat, background: LoomPixelImage) -> LoomPixelImage? {
    avatarStillImage(["label": .string(text), "labelSize": .double(size)], size: CGSize(width: background.width, height: background.height), images: ["backdrop": background])
}

func avatarCompositedImage(from image: LoomPixelImage, zoom: CGFloat, offset: CGPoint, background: LoomPixelImage) -> LoomPixelImage? {
    avatarStillImage(["zoom": .double(zoom), "x": .double(offset.x), "y": .double(offset.y)], size: CGSize(width: image.width, height: image.height),
        images: ["backdrop": background, "source": image])
}

private func avatarStillImage(_ state: [String: Value], size: CGSize, images: [String: LoomPixelImage] = [:]) -> LoomPixelImage? {
    let state = images.keys.reduce(into: state.merging(["width": .double(size.width), "height": .double(size.height)]) { $1 }) { $0[$1] = .string($1) }
    return TelegramThemeInk.avatarStill.renderIfPossible(state: state, theme: .light, images: images, size: size) { $0.renderedImage(scale: 1) }
}

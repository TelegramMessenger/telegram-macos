import Foundation
import CoreGraphics
import LoomUI

final class AIAssistantLoomImages: LoomImageSource {
    init() {}

    func handles(_ name: String) -> Bool {
        return name == "ai.logo"
    }

    func loadImage(_: String, size _: CGSize, scale _: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(AIAssistantArtwork.dictatorLogo(size: 84) ?? AIAssistantArtwork.badge(size: 84), false)
        return nil
    }
}

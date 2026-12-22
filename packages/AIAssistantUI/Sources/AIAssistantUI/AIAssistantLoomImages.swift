import Foundation
import LoomCore
import InputDataUI
import LoomUI

final class AIAssistantLoomImages: LoomImageSource, LoomBoundLibrary {
    init(_ arguments: LoomScreenArguments) {}

    func bind(_ screen: inout LoomScreenConfiguration) { screen.images = self }

    func handles(_ name: String) -> Bool {
        return name == "ai.logo"
    }

    func loadImage(_: String, size _: CGSize, scale _: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        update(AIAssistantArtwork.dictatorLogo(size: 84) ?? AIAssistantArtwork.badge(size: 84), false)
        return nil
    }
}

import Foundation
import CoreGraphics
import LoomUI

public final class AIAssistantLoomImages: LoomImageSource {
    public init() {}

    public func handles(_ name: String) -> Bool {
        return name == "ai.logo"
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(AIAssistantArtwork.dictatorLogo(size: 84) ?? AIAssistantArtwork.badge(size: 84), false)
        return nil
    }
}

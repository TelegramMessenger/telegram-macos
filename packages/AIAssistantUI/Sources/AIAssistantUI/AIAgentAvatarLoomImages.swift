import Foundation
import CoreGraphics
import LoomAppKit
import LoomUI

final class AIAgentAvatarLoomImages: LoomImageSource {
    static let prefix = "agentAvatar:"

    init() {}

    func handles(_ name: String) -> Bool {
        return name.hasPrefix(AIAgentAvatarLoomImages.prefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let parts = name.dropFirst(AIAgentAvatarLoomImages.prefix.count).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 4, let palette = Int(parts[parts.count - 3]), let shape = Int(parts[parts.count - 2]) else {
            update(nil, false)
            return nil
        }
        let emoji = parts[0 ..< parts.count - 3].joined(separator: ":")
        let mode = parts[parts.count - 1]
        let image = AIAgentAvatarArtwork.image(emoji: emoji, palette: palette, shape: shape, size: min(size.width, size.height) * scale, drawsEmoji: mode != "0", flipped: mode == "2")
        update(mode == "2" ? image.flatMap { LoomImageTransform.undoOrientation(.downMirrored, of: $0) } : image, false)
        return nil
    }
}

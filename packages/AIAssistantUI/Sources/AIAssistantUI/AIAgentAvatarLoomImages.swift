import Foundation
import LoomApp
import InputDataUI

final class AIAgentAvatarLoomImages: LoomBoundLibrary {
    static let images = LoomChainedImageSource(.prefix("agentAvatar:")) { name, size, scale, _, update in
        let parts = name.dropFirst("agentAvatar:".count).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 4, let palette = Int(parts[parts.count - 3]), let shape = Int(parts[parts.count - 2]) else {
            update(nil, false)
            return nil
        }
        let emoji = parts[0 ..< parts.count - 3].joined(separator: ":")
        let mode = parts[parts.count - 1]
        let image = AIAgentAvatarArtwork.image(emoji: emoji, palette: palette, shape: shape, size: min(size.width, size.height) * scale, drawsEmoji: mode != "0")
        update(image, false)
        return nil
    }

    init(_ arguments: LoomScreenArguments) {}

    func bind(_ screen: inout LoomScreenConfiguration) { screen.images = Self.images }
}

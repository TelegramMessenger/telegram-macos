import Foundation
import LoomCore
import LoomUI
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramUtils

func reactionId(_ reaction: MessageReaction.Reaction) -> String {
    switch reaction {
    case let .builtin(value): return value
    case let .custom(fileId): return "custom:\(fileId)"
    case .stars: return "stars"
    }
}

func reactionImages(context: any AccountContextProtocol, fallback: LoomImageSource?) -> LoomMediaImages {
    let postbox = context.account.postbox
    let available = context.reactions.available?.enabled ?? []
    return LoomMediaImages(fallback: fallback) { key in
        guard key.hasPrefix("reaction:"), let reaction = available.first(where: { "reaction:" + reactionId($0.value) == key }) else { return nil }
        let file = reaction.centerAnimation?._parse() ?? reaction.selectAnimation._parse()
        return LoomMediaImages.Item(media: file, dimensions: nil, arguments: { size, _, _ in
            TransformImageArguments(corners: .init(), imageSize: CGSize(width: size.width * 2, height: size.height * 2), boundingSize: size)
        }) { scale in
            chatMessageSticker(postbox: postbox, file: .standalone(media: file), small: false, scale: scale)
        }
    }
}

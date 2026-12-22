import Foundation
import LoomCore
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramUtils
import LoomUI

func reactionId(_ reaction: MessageReaction.Reaction) -> String {
    switch reaction {
    case let .builtin(value): return value
    case let .custom(fileId): return "custom:\(fileId)"
    case .stars: return "stars"
    }
}

final class ReactionsLoomImages: LoomImageSource {
    private static let prefix = "reaction:"
    private let postbox: Postbox
    private let available: [AvailableReactions.Reaction]
    private var cache: [String: LoomPixelImage] = [:]

    init(context: any AccountContextProtocol) {
        self.postbox = context.account.postbox
        self.available = context.reactions.available?.enabled ?? []
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(ReactionsLoomImages.prefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if let image = cache[name] {
            update(image, false)
            return nil
        }
        let id = String(name.dropFirst(ReactionsLoomImages.prefix.count))
        guard let reaction = available.first(where: { reactionId($0.value) == id }) else { return nil }
        let file = reaction.centerAnimation?._parse() ?? reaction.selectAnimation._parse()
        let arguments = TransformImageArguments(corners: .init(), imageSize: NSMakeSize(size.width * 2, size.height * 2), boundingSize: size, emptyColor: nil)
        let signal = chatMessageSticker(postbox: postbox, file: .standalone(media: file), small: false, scale: scale)
            |> map { value in value.execute(arguments, value.data)?.makeImage() }
            |> deliverOnMainQueue
        let disposable = signal.start(next: { [weak self] image in
            guard let image else { return }
            self?.cache[name] = image
            update(image, false)
        })
        return LoomImageRequest { disposable.dispose() }
    }
}

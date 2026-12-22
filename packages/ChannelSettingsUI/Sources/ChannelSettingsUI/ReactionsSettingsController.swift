import Foundation
import LoomAppKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import LoomUI

public enum ReactionSettingsMode: String {
    case group
    case channel
    case quick
}

public func ReactionsSettingsController(context: any AccountContextProtocol, peerId: PeerId, allowedReactions: PeerAllowedReactions?, mode: ReactionSettingsMode) -> LoomScreenHost? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let picker = mode == .group ? context.reactions.available.map { ChannelSettingsLoomScreens.reactionPicker(context, peerId, $0) } : nil
    let state: [String: Value] = ["peer": .string(String(peerId.toInt64())), "mode": .string(mode.rawValue),
        "allowed": allowedReactionsValue(allowedReactions), "hasPicker": .bool(picker != nil)]
    let title = mode == .quick ? environment.context.localize("Reaction.Settings.Quick.Title") : nil
    guard let screen = LoomScreens.make(.bundled(id: "peerinfo.reactions", bundle: .module), environment: environment, account: context, title: title, state: state, libraries: picker) as? LoomScreenController else {
        return nil
    }
    screen.images = ReactionsLoomImages(context: context)
    return screen
}

private func reactionId(_ reaction: MessageReaction.Reaction) -> String {
    switch reaction {
    case let .builtin(value): return value
    case let .custom(fileId): return "custom:\(fileId)"
    case .stars: return "stars"
    }
}

private func allowedReactionsValue(_ allowed: PeerAllowedReactions?) -> Value {
    switch allowed {
    case let .limited(reactions)?:
        return .record(["chat": .string("some"), "ids": .list(reactions.map { .string(reactionId($0)) })])
    case .empty?:
        return .record(["chat": .string("none"), "ids": .list([])])
    case .all?, nil:
        return .record(["chat": .string("all"), "ids": .list([])])
    }
}

public final class ReactionsLoomImages: LoomImageSource {
    private static let prefix = "reaction:"
    private let postbox: Postbox
    private let available: [AvailableReactions.Reaction]
    private var cache: [String: TransformImageResult] = [:]

    public init(context: any AccountContextProtocol) {
        self.postbox = context.account.postbox
        self.available = context.reactions.available?.enabled ?? []
    }

    public func handles(_ name: String) -> Bool {
        name.hasPrefix(ReactionsLoomImages.prefix)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping LoomImagePipeline.Deliver) -> LoomImageRequest? {
        if let image = cache[name]?.image {
            update(image, false)
            return nil
        }
        let id = String(name.dropFirst(ReactionsLoomImages.prefix.count))
        guard let reaction = available.first(where: { reactionId($0.value) == id }) else { return nil }
        let file = reaction.centerAnimation?._parse() ?? reaction.selectAnimation._parse()
        let arguments = TransformImageArguments(corners: .init(), imageSize: CGSize(width: size.width * 2, height: size.height * 2), boundingSize: size, emptyColor: nil)
        let signal = chatMessageSticker(postbox: postbox, file: .standalone(media: file), small: false, scale: scale)
            |> map { value in value.execute(arguments, value.data).map { TransformImageResult($0.makeImage(), $0.isHighQuality) } }
            |> deliverOnMainQueue
        let disposable = signal.start(next: { [weak self] result in
            guard let result, let image = result.image else { return }
            self?.cache[name] = result
            update(image, false)
        })
        return LoomImageRequest { disposable.dispose() }
    }
}

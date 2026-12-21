import LoomAppKit; import ColorEquality; import FoundationUtils
import Postbox
import TelegramCore
import TelegramMediaResources
import FeatureNavigation
import TelegramContext
import InlineStickerLayer
import TelegramMedia
import TelegramUtils
import LoomCore
import LoomUI

final class StoryInputReactionLayer: LoomHostedLayer {
    let layer = CALayer()
    let reaction: MessageReaction.Reaction
    let serial: Int
    let appear: Bool
    private let sticker: InlineStickerItemLayer

    init?(_ reaction: MessageReaction.Reaction, serial: Int, state: StoryInteraction.State, context: any AccountContextProtocol, appear: Bool) {
        guard let sticker = Self.makeSticker(reaction, state: state, context: context, appear: appear) else { return nil }
        self.reaction = reaction
        self.serial = serial
        self.appear = appear
        self.sticker = sticker
        layer.masksToBounds = false
        layer.addSublayer(sticker)
        sticker.isPlayable = appear
    }

    var media: String { "storyInput:reaction:\(serial)" }

    var value: Value {
        .record(["key": .string("\(serial)"), "media": .string(media), "appear": .bool(appear)])
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let side = sticker.frame.size
        sticker.frame = CGRect(x: round((size.width - side.width) / 2), y: round((size.height - side.height) / 2), width: side.width, height: side.height)
    }

    private static func makeSticker(_ reaction: MessageReaction.Reaction, state: StoryInteraction.State, context: any AccountContextProtocol, appear: Bool) -> InlineStickerItemLayer? {
        let size = NSMakeSize(25, 25)
        switch reaction {
        case let .custom(fileId):
            return InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size, playPolicy: .onceEnd)
        case .builtin:
            if reaction == .defaultStoryLike {
                let file = TelegramMediaFile(fileId: .init(namespace: 0, id: 0), partialReference: nil, resource: LocalBundleResource(name: "Icon_StoryLike_Holder", ext: "", color: darkAppearance.colors.redUI), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "bundle/jpeg", size: nil, attributes: [], alternativeRepresentations: [])
                return InlineStickerItemLayer(account: context.account, file: file, size: NSMakeSize(30, 30), playPolicy: .onceEnd, textColor: .init(0xffffff))
            }
            guard let animation = state.reactions?.reactions.first(where: { $0.value == reaction }) else { return nil }
            return InlineStickerItemLayer(account: context.account, file: appear ? animation.activateAnimation._parse() : animation.selectAnimation._parse(), size: size, playPolicy: .onceEnd)
        case .stars:
            return nil
        }
    }
}

enum StoryInputReactionEffect {
    static func play(_ reaction: StoryReactionAction, in anchor: LoomPresentationHost, context: any AccountContextProtocol) {
        let icon: TelegramMediaFile
        let play: () -> Void
        switch reaction.item {
        case let .custom(fileId, file):
            guard let file else { return }
            icon = file
            play = { [weak anchor] in
                guard let anchor else { return }
                anchor.layer?.masksToBounds = false
                guard let player = FeatureSceneEffectsHooks.makeCustomReactionEffectView(frame: NSMakeSize(80, 80).bounds, context: context, fileId: fileId, onFinish: {}) else {
                    return
                }
                player.frame = player.frame.size.centered(in: anchor.frame.size.bounds)
                anchor.addSubview(player)
            }
        case let .builtin(string):
            guard let available = context.reactions.available?.reactions.first(where: { $0.value.string.withoutColorizer == string.withoutColorizer }) else { return }
            icon = available.selectAnimation._parse()
            let effect = available.aroundAnimation?._parse()
            play = { [weak anchor] in
                guard let anchor, let effect else { return }
                anchor.layer?.masksToBounds = false
                let player = InlineStickerItemLayer(account: context.account, file: effect, size: NSMakeSize(80, 80), playPolicy: .playCount(1))
                player.isPlayable = true
                player.superview = anchor
                player.frame = player.frame.size.centered(in: anchor.frame.size.bounds)
                anchor.layer?.addSublayer(player)
                player.triggerOnState = (.finished, { [weak player] _ in
                    player?.removeFromSuperlayer()
                })
            }
        case .stars:
            return
        }

        guard let fromRect = reaction.fromRect else {
            play()
            return
        }
        let layer = InlineStickerItemLayer(account: context.account, file: icon, size: NSMakeSize(25, 25))
        let toRect = anchor.convert(anchor.frame.size.bounds, to: nil)
        let from = CGPoint(x: fromRect.midX, y: fromRect.midY)
        let to = CGPoint(x: toRect.midX, y: toRect.midY)
        LoomParabola.animate(layer, fromPoint: from, toPoint: to, in: context.window, completion: { _ in
            DispatchQueue.main.async { play() }
        })
    }
}

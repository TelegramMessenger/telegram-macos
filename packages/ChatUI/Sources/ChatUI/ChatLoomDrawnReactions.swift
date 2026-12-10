import AppKit
import InlineStickerLayer
import InputView
import LoomCore
import LoomUI
import MessageUtils
import Postbox
import SceneEffects
import TelegramCore
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit

enum ChatLoomDrawnReactions {
    typealias Reaction = ChatReactionsLayout.Reaction

    private static let avatarMask = generateImage(CGSize(width: 20, height: 20), contextGenerator: { size, context in
        context.setFillColor(NSColor.white.cgColor)
        context.fillEllipse(in: CGRect(origin: .zero, size: size))
        context.setBlendMode(.clear)
        context.fillEllipse(in: CGRect(x: -13, y: -1, width: 22, height: 22))
    }, scale: 2)

    private static var starIcon: (source: ObjectIdentifier, image: CGImage)?
    private static var tagImages: (source: ObjectIdentifier, images: [String: CGImage])?

    private static func starImage() -> CGImage {
        let icon = TelegramThemeHooks.shared.image(.iconStarCurrency)
        if let cached = starIcon, cached.source == ObjectIdentifier(icon) { return cached.image }
        let image = icon.precomposed()
        starIcon = (ObjectIdentifier(icon), image)
        return image
    }

    private static func tagImage(_ theme: ChatReactionsLayout.Theme) -> CGImage? {
        guard let background = theme.tagBackground else { return nil }
        let template = TelegramThemeHooks.shared.image(.iconReactionTagBackground)
        let key = ChatLoomTextBubble.color(theme.selectedColor)
        if let cached = tagImages, cached.source == ObjectIdentifier(template), let image = cached.images[key] { return image }
        var images = tagImages?.source == ObjectIdentifier(template) ? tagImages?.images ?? [:] : [:]
        if images.count >= 16 { images.removeAll() }
        let image = background.precomposed()
        images[key] = image
        tagImages = (ObjectIdentifier(template), images)
        return image
    }

    static func id(_ value: MessageReaction.Reaction) -> String {
        switch value {
        case let .builtin(emoji): return "builtin.\(emoji)"
        case let .custom(fileId): return "custom.\(fileId)"
        case .stars: return "stars"
        }
    }

    static func iconID(_ value: MessageReaction.Reaction) -> String {
        "reaction-icon-" + id(value)
    }

    static func layout(_ item: HostedRowItem?) -> ChatReactionsLayout? {
        (item as? ChatReactionsRow)?.reactionsLayout
    }

    static func reaction(in item: HostedRowItem?, id: String) -> Reaction? {
        layout(item)?.reactions.first { Self.id($0.value.value) == id }
    }

    static func reaction(in item: HostedRowItem?, frame: CGRect, at point: CGPoint) -> Reaction? {
        let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        return layout(item)?.reactions.first { $0.rect.contains(local) }
    }

    static func showMenu(_ reaction: Reaction, event: NSEvent, root: LoomView) -> Bool {
        if reaction.value.value == .stars {
            reaction.starReact()
            return true
        }
        guard let menu = reaction.loadMenu() else { return false }
        menu.onClose = { [weak reaction] in reaction?.cancelMenu() }
        AppMenu.show(menu: menu, event: event, for: root)
        return true
    }

    static func presentation(_ layout: ChatReactionsLayout, frame: CGRect, images: ChatLoomBubbleImages) -> Value {
        let mask = layout.reactions.contains { $0.avatars.count > 1 } ? Self.avatarMask.flatMap { images.admit([$0])?.first } : nil
        let chips = layout.reactions.map { reaction -> Value in
            let rect = reaction.rect
            let theme = reaction.presentation
            let selected = reaction.value.isSelected
            let fg = selected ? theme.textSelectedColor : theme.textColor
            let iconSize = theme.reactionSize.width
            let contentX = theme.insetOuter + iconSize + theme.insetInner
            let icon = icon(reaction, side: iconSize, tint: fg, images: images)
            let peers = reaction.avatars.map(\.peer)
            let avatarAssets = peers.map { peer in
                let name = ChatLoomDrawnChromeAvatars.name(peer, message: reaction.message)
                return ChatLoomDrawnRowChrome.Avatar(peer: peer, message: reaction.message, name: name, frame: .zero, border: 0, borderColor: nil)
            }
            if !avatarAssets.isEmpty { images.chrome.register(avatarAssets, account: reaction.context.account) }
            let avatars: [Value] = avatarAssets.enumerated().reversed().map { index, avatar in
                var fields: [String: Value] = ["id": .string(avatar.name), "x": .double(contentX + CGFloat(index) * 12)]
                if index > 0, let mask { fields["mask"] = .string(mask) }
                return .record(LoomRecord(fields))
            }
            let tip = peers.isEmpty ? ReactionCountTooltip.string(reaction.value.count) : peers.map(\.displayTitle).joined(separator: ", ")
            let iconY: CGFloat = floor((rect.height - iconSize) / 2)
            var fields: [String: Value] = [
                "id": .string(id(reaction.value.value)),
                "x": .double(frame.minX + rect.minX), "y": .double(frame.minY + rect.minY), "w": .double(rect.width), "h": .double(rect.height),
                "ix": .double(theme.insetOuter), "iy": .double(iconY), "iw": .double(iconSize),
                "bg": .string(ChatLoomTextBubble.color(theme.bgColor)), "fg": .string(ChatLoomTextBubble.color(fg)), "tx": .double(contentX),
                "tip": .string(tip), "label": .string(reaction.accessibilityLabel(details: tip))
            ]
            if let image = icon.image { fields["image"] = .string(image) }
            if let animated = icon.animated { fields["emoji"] = .string(animated) }
            if !icon.fallback.isEmpty { fields["fallback"] = .string(icon.fallback) }
            if icon.template { fields["tint"] = .string(ChatLoomTextBubble.color(fg)) }
            if selected {
                fields["selected"] = .bool(true)
                fields["selection"] = .string(ChatLoomTextBubble.color(theme.selectedColor))
                if let tagImage = Self.tagImage(theme).flatMap({ images.admit([$0])?.first }) { fields["tagImage"] = .string(tagImage) }
            }
            if reaction.mode == .tag { fields["tag"] = .bool(true) }
            if reaction.mode == .full { fields["count"] = .bool(true) }
            if let text = reaction.text, !text.attributedString.string.isEmpty {
                fields["text"] = .string(text.attributedString.string)
                let textY: CGFloat = floor((rect.height - text.layoutSize.height) / 2)
                let textWidth: CGFloat = max(0, rect.width - contentX)
                fields["ty"] = .double(textY)
                fields["tw"] = .double(textWidth)
            }
            if !avatars.isEmpty {
                fields["avatars"] = .list(avatars)
                fields["avatarSize"] = .double(theme.avatarSize.width)
                let avatarY: CGFloat = floor((rect.height - theme.avatarSize.height) / 2)
                fields["avatarY"] = .double(avatarY)
            }
            if reaction.value.value == .stars { fields["stars"] = .bool(true) }
            if let value = reaction.accessibilityValue, !value.isEmpty { fields["value"] = .string(value) }
            return .record(LoomRecord(fields))
        }
        return .list(chips)
    }

    private static func icon(_ reaction: Reaction, side: CGFloat, tint: NSColor, images: ChatLoomBubbleImages) -> (image: String?, animated: String?, fallback: String, template: Bool) {
        let file: TelegramMediaFile
        var fallback = reaction.value.value.string
        switch reaction.source {
        case let .builtin(source):
            guard !reaction.value.value.isEmpty else { return (nil, nil, "", false) }
            file = source.staticIcon._parse()
        case let .custom(fileId, custom, _):
            if let custom, !custom.isAnimatedSticker, !custom.isVideoSticker, !custom.isVideo {
                file = custom
                fallback = reaction.accessibilityEmoji ?? ""
            } else {
                let attribute = TextInputTextCustomEmojiAttribute(fileId: fileId, file: custom, emoji: "")
                let name = ChatLoomDrawnInlineEmoji.register(InlineStickerItem(source: .attribute(attribute)), textColor: tint)
                return (nil, name, "", false)
            }
        case .stars:
            return (images.admit([starImage()])?.first, nil, "⭐", false)
        }
        let size = CGSize(width: side, height: side)
        return (images.sticker(file, account: reaction.context.account, size: size, fallback: fallback), nil, fallback, file.paintToText)
    }
}

final class ChatLoomDrawnStarsReactionEffect: LoomNativePlaybackControl {
    static let source = "chat-reaction-stars-effect"
    private let host = View()
    private let effect = StarsButtonEffectLayer()

    init() {
        host.isEventLess = true
        effect.isPlaying = false
        host.layer?.addSublayer(effect)
    }

    var view: NSView { host }

    func setPlayable(_ playable: Bool) {
        effect.isPlaying = playable
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        effect.frame = CGRect(origin: .zero, size: element.frame.size)
        effect.update(size: element.frame.size)
    }
}

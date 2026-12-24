import Colors
import InputDataUI
import Foundation; import PlatformServices
import ChatDrawnRows
import InlineStickerLayer
import InputView
import LoomCore
import LoomUI
import TelegramCore
import TelegramTheme
import TelegramUtils
import HostedRows

public enum ChatLoomDrawnReactions {
    public typealias Reaction = ChatReactionsLayout.Reaction

    private static var starIcon: (source: LoomImage, image: LoomPixelImage)?
    private static var tagImages: (source: LoomImage, images: [String: LoomPixelImage])?

    private static func starImage() -> LoomPixelImage {
        let icon = TelegramThemeHooks.shared.image(.iconStarCurrency)
        if let cached = starIcon, cached.source == icon { return cached.image }
        let image = icon.precomposed()
        starIcon = (icon, image)
        return image
    }

    private static func tagImage(_ theme: ChatReactionsLayout.Theme) -> LoomPixelImage? {
        let template = TelegramThemeHooks.shared.image(.iconReactionTagBackground)
        let key = ChatLoomTextBubble.color(theme.selectedColor)
        if let cached = tagImages, cached.source == template, let image = cached.images[key] { return image }
        var images = tagImages?.source == template ? tagImages?.images ?? [:] : [:]
        if images.count >= 16 { images.removeAll() }
        guard let image = theme.tagImage(template) else { return nil }
        images[key] = image
        tagImages = (template, images)
        return image
    }

    public static func id(_ value: MessageReaction.Reaction) -> String {
        switch value {
        case let .builtin(emoji): return "builtin.\(emoji)"
        case let .custom(fileId): return "custom.\(fileId)"
        case .stars: return "stars"
        }
    }

    public static func iconID(_ value: MessageReaction.Reaction) -> String {
        "reaction-icon-" + id(value)
    }

    public static func layout(_ item: HostedRowItem?) -> ChatReactionsLayout? {
        (item as? ChatReactionsRow)?.reactionsLayout
    }

    public static func reaction(in item: HostedRowItem?, id: String) -> Reaction? {
        layout(item)?.reactions.first { Self.id($0.value.value) == id }
    }

    public static func reaction(in item: HostedRowItem?, frame: CGRect, at point: CGPoint) -> Reaction? {
        let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        return layout(item)?.reactions.first { $0.rect.contains(local) }
    }

    public static func showMenu(_ reaction: Reaction, event: PlatformInputEvent, root: LoomView) -> Bool {
        if reaction.value.value == .stars {
            reaction.starReact()
            return true
        }
        guard let menu = reaction.loadMenu() else { return false }
        menu.options.onClose = { [weak reaction] in reaction?.cancelMenu() }
        LoomMenuHost.present(menu, event: event, for: root)
        return true
    }

    public static func presentation(_ layout: ChatReactionsLayout, frame: CGRect, images: ChatLoomBubbleImages) -> Value {

        let chips = layout.reactions.map { reaction -> Value in
            let rect = reaction.rect
            let theme = reaction.presentation
            let selected = reaction.value.isSelected
            let fg = selected ? theme.textSelectedColor : theme.textColor
            let overlay = theme.overlay
            let iconSize = theme.reactionSize.width
            let icon = icon(reaction, side: iconSize, tint: fg, images: images)
            let peers = reaction.avatars
            let avatarAssets: [ChatLoomDrawnRowChrome.Avatar] = peers.map { peer in
                let name = ChatLoomDrawnChromeAvatars.name(peer, message: reaction.message)
                return (peer: peer, message: reaction.message, name: name, frame: .zero)
            }
            if !avatarAssets.isEmpty { images.chrome.register(avatarAssets, account: reaction.context.account) }
            let avatars: [Value] = avatarAssets.enumerated().reversed().map { index, avatar in
                var fields: [String: Value] = ["id": .string(avatar.name), "index": .int(index)]
                fields["overlap"] = .bool(index > 0)
                return .record(LoomRecord(fields))
            }
            var fields: [String: Value] = [
                "id": .string(id(reaction.value.value)),
                "x": .double(frame.minX + rect.minX), "y": .double(frame.minY + rect.minY), "w": .double(rect.width), "h": .double(rect.height),
                "ix": .double(theme.insetOuter), "iw": .double(iconSize), "inner": .double(theme.insetInner),
                "bg": overlay ? .null : .string(ChatLoomTextBubble.color(theme.bgColor)), "fg": overlay && !selected ? .null : .string(ChatLoomTextBubble.color(fg)),
                "peerNames": .list(peers.map { .string($0.displayTitle) }), "total": .int(Int(reaction.value.count)),
                "alt": .string(reaction.accessibilityEmoji ?? "")
            ]
            if let image = icon.image { fields["image"] = .string(image) }
            if let animated = icon.animated { fields["emoji"] = .string(animated) }
            if !icon.fallback.isEmpty { fields["fallback"] = .string(icon.fallback) }
            if icon.template { fields["tint"] = .bool(true) }
            if overlay { fields["ov"] = .bool(true) }
            if selected {
                fields["selected"] = .bool(true)
                fields["selection"] = .string(ChatLoomTextBubble.color(theme.selectedColor))
                if reaction.mode == .tag, let tagImage = Self.tagImage(theme).flatMap({ images.admit([$0])?.first }) { fields["tagImage"] = .string(tagImage) }
            }
            if reaction.mode == .tag { fields["tag"] = .bool(true) }
            if reaction.mode == .full { fields["count"] = .bool(true) }
            if let text = reaction.text, !text.value.string.isEmpty {
                fields["text"] = .string(text.value.string)
                fields["textHeight"] = .double(text.layoutSize.height)
            }
            if !avatars.isEmpty {
                fields["avatars"] = .list(avatars)
                fields["avatarSize"] = .double(theme.avatarSize.width)
                fields["avatarHeight"] = .double(theme.avatarSize.height)
            }
            if reaction.value.value == .stars { fields["stars"] = .bool(true) }
            return .record(LoomRecord(fields))
        }
        return .list(chips)
    }

    private static func icon(_ reaction: Reaction, side: CGFloat, tint: PlatformColor, images: ChatLoomBubbleImages) -> (image: String?, animated: String?, fallback: String, template: Bool) {
        let file: TelegramMediaFile
        var fallback = reaction.value.value.string
        switch reaction.source {
        case let .builtin(source):
            guard !reaction.value.value.isEmpty else { return (nil, nil, "", false) }
            file = sharedParsedReactionFile(source.staticIcon)
        case let .custom(fileId, custom):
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
        if let artwork = ChatLoomDrawnInlineEmoji.bundleArtwork(file, side: side, template: file.paintToText), let name = images.admit([artwork])?.first {
            return (name, nil, fallback, file.paintToText)
        }
        if let bundle = ChatLoomDrawnInlineEmoji.bundle(file, tint: file.paintToText ? tint : nil) {
            return (nil, bundle, fallback, false)
        }
        let size = CGSize(width: side, height: side)
        let name = images.sticker(file, account: reaction.context.account, size: size, fallback: fallback, tint: file.paintToText ? tint : nil)
        if let name, images.isPendingSticker(name) { return (nil, name, fallback, false) }
        return (name, nil, fallback, file.paintToText)
    }
}

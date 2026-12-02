import Cocoa
import InputDataUI
import InlineStickerLayer
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import InlineStickers
import TelegramCore
import InputView
import TelegramTheme
import TelegramUtils
import TGUIKit

enum ChatHeaderMonoforumLoom {
    static let height: CGFloat = 40
    static let fontSize: CGFloat = 14
    static let insetTop: CGFloat = 3
    static let insetBottom: CGFloat = 5
    static let insetSide: CGFloat = 10

    static func make(_ chatInteraction: ChatInteraction, frame: NSRect) -> ChatHeaderMonoforumLoomView? {
        guard let environment = ChatHeaderLoomPanels.environment(chatInteraction) else { return nil }
        return ChatHeaderMonoforumLoomView(chatInteraction, environment: environment, state: ChatHeaderState(main: .none), frame: frame)
    }

    static func textY(_ textHeight: CGFloat) -> CGFloat {
        round((height - textHeight) / 2) - insetBottom + insetTop
    }

    static let lineHeight: CGFloat = {
        let layout = TextViewLayout(.initialize(string: "A", color: .black, font: .normal(.title)))
        layout.measure(width: .greatestFiniteMagnitude)
        return layout.layoutSize.height
    }()

    static func firstTab(_ chatInteraction: ChatInteraction, selected: Int64?) -> (title: String, selected: Bool) {
        if let user = chatInteraction.presentation.mainPeer as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.hasForum), botInfo.flags.contains(.forumManagedByUser) {
            return (L.chatMonoforum.newChat, selected == nil || selected == Message.newTopicThreadId)
        }
        return (L.chat.monoforumUIAllTab, selected == nil)
    }

    static func movable(_ items: [MonoforumItem]) -> (tabs: Range<Int>, pinned: [Int64]) {
        var firstPinnedTab: Int?
        var pinned: [Int64] = []
        for (i, item) in items.enumerated() where item.pinnedIndex != nil {
            if firstPinnedTab == nil { firstPinnedTab = i + 1 }
            pinned.append(item.uniqueId)
        }
        let firstTab = firstPinnedTab ?? 0
        return (firstTab..<(firstTab + pinned.count), pinned)
    }

    static func moved(_ pinned: [Int64], in tabs: Range<Int>, from: Int, to: Int) -> [Int64]? {
        guard tabs.contains(from), tabs.contains(to) else { return nil }
        var pinned = pinned
        pinned.move(at: from - tabs.lowerBound, to: to - tabs.lowerBound)
        return pinned
    }

    static func unreadBadge(count: Int, muted: Bool) -> CGImage {
        let textColor: NSColor = muted && !theme.colors.parent.isMonochrome ? .white : theme.colors.underSelectedColor
        let attributedString = NSAttributedString.initialize(string: "\(count.prettyNumber)", color: textColor, font: .medium(.short))
        let textLayout = TextNode.layoutText(maybeNode: nil, attributedString, nil, 1, .start, NSMakeSize(CGFloat.greatestFiniteMagnitude, CGFloat.greatestFiniteMagnitude), nil, false, .center)
        var size = NSMakeSize(textLayout.0.size.width + 8, textLayout.0.size.height + 5)
        size = NSMakeSize(max(size.height, size.width), size.height)
        return generateImage(size, rotatedContext: { size, ctx in
            let rect = NSMakeRect(0, 0, size.width, size.height)
            ctx.clear(rect)
            ctx.setFillColor(theme.colors.background.cgColor)
            let outerPath = CGMutablePath()
            outerPath.addRoundedRect(in: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2)
            outerPath.closeSubpath()
            ctx.addPath(outerPath)
            ctx.fillPath()
            let insetRect = rect.insetBy(dx: 1, dy: 1)
            ctx.setFillColor(muted ? theme.colors.grayIcon.cgColor : theme.colors.accentIcon.cgColor)
            let innerPath = CGMutablePath()
            innerPath.addRoundedRect(in: insetRect, cornerWidth: insetRect.height / 2, cornerHeight: insetRect.height / 2)
            innerPath.closeSubpath()
            ctx.addPath(innerPath)
            ctx.fillPath()
            let focus = rect.focus(textLayout.0.size)
            textLayout.1.draw(focus.offsetBy(dx: 0, dy: -1), in: ctx, backingScaleFactor: System.backingScale, backgroundColor: .white)
        })!
    }

    static func pinnedBadge() -> CGImage {
        let pinned = TelegramThemeHooks.shared.image(.iconMonoforumPin).precomposed(theme.colors.background, flipVertical: true)
        let paddingHorizontal: CGFloat = 4
        let paddingVertical: CGFloat = 2
        let badgeSize = NSSize(width: pinned.backingSize.width + paddingHorizontal * 2, height: pinned.backingSize.height + paddingVertical * 2 + 2)
        return generateImage(badgeSize, rotatedContext: { size, ctx in
            let rect = NSMakeRect(0, 0, size.width, size.height)
            ctx.clear(rect)
            ctx.setFillColor(theme.colors.background.cgColor)
            let outerPath = CGMutablePath()
            outerPath.addRoundedRect(in: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2)
            outerPath.closeSubpath()
            ctx.addPath(outerPath)
            ctx.fillPath()
            let insetRect = rect.insetBy(dx: 1, dy: 1)
            ctx.setFillColor(theme.colors.badgeMuted.cgColor)
            let innerPath = CGMutablePath()
            innerPath.addRoundedRect(in: insetRect, cornerWidth: insetRect.height / 2, cornerHeight: insetRect.height / 2)
            innerPath.closeSubpath()
            ctx.addPath(innerPath)
            ctx.fillPath()
            let y = (size.height - pinned.backingSize.height) / 2
            ctx.draw(pinned, in: NSRect(x: paddingHorizontal, y: y, width: pinned.backingSize.width, height: pinned.backingSize.height))
        })!
    }
}

final class ChatHeaderMonoforumImages: LoomImageSource {
    static let avatarPrefix = "monoforum.avatar."
    static let topicPrefix = "monoforum.topic."
    static let emojiPrefix = "monoforum.emoji."

    let icons = ChatHeaderClusterImages()
    private let context: any AccountContextProtocol
    private let fallback: LoomImageSource?
    private var peers: [Int64: EnginePeer] = [:]
    private var files: [String: TelegramMediaFile] = [:]
    private var generated: [String: CGImage] = [:]
    private var generatedTheme: ObjectIdentifier?

    init(context: any AccountContextProtocol, fallback: LoomImageSource?) {
        self.context = context
        self.fallback = fallback
    }

    func cached(_ key: String, _ make: () -> CGImage) -> CGImage {
        let identity = ObjectIdentifier(theme)
        if generatedTheme != identity {
            generatedTheme = identity
            generated.removeAll()
        }
        if let image = generated[key] {
            return image
        }
        let image = make()
        generated[key] = image
        return image
    }

    func avatar(_ peer: EnginePeer) -> String {
        let key = peer.id.toInt64()
        peers[key] = peer
        return ChatHeaderMonoforumImages.avatarPrefix + String(key)
    }

    func topic(_ file: TelegramMediaFile, key: Int64) -> String {
        let id = ChatHeaderMonoforumImages.topicPrefix + String(key)
        files[id] = file
        return id
    }

    func emoji(_ fileId: Int64) -> String {
        ChatHeaderMonoforumImages.emojiPrefix + String(fileId)
    }

    func handles(_ name: String) -> Bool {
        icons.handles(name) || fallback?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if icons.handles(name) {
            return icons.loadImage(name, size: size, scale: scale, update: update)
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        let color = NSColor(cgColor: tint) ?? theme.colors.text
        if id.hasPrefix(ChatHeaderMonoforumImages.avatarPrefix) {
            guard let raw = Int64(id.dropFirst(ChatHeaderMonoforumImages.avatarPrefix.count)), let peer = peers[raw] else { return nil }
            return ChatHeaderMonoforumAvatarMedia(account: context.account, peer: peer, side: max(1, size.width - 3))
        }
        if id.hasPrefix(ChatHeaderMonoforumImages.topicPrefix) {
            guard let file = files[id] else { return nil }
            return ChatHeaderMonoforumStickerMedia(InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: .framesCount(1), textColor: color), context: context)
        }
        if id.hasPrefix(ChatHeaderMonoforumImages.emojiPrefix) {
            guard let fileId = Int64(id.dropFirst(ChatHeaderMonoforumImages.emojiPrefix.count)) else { return nil }
            let emoji = TextInputTextCustomEmojiAttribute(fileId: fileId, file: nil, emoji: clown)
            return ChatHeaderMonoforumStickerMedia(InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: size, playPolicy: .framesCount(1), textColor: color), context: context)
        }
        return fallback?.inlineMedia(id, size: size, tint: tint)
    }
}

final class ChatHeaderMonoforumAvatarMedia: LoomInlineMedia {
    private final class Holder: CALayer {
        let avatar = CALayer()
        var side: CGFloat = 0
        override func layoutSublayers() {
            super.layoutSublayers()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            avatar.frame = CGRect(x: 0, y: contentsAreFlipped() ? 3 : bounds.height - 3 - side, width: side, height: side)
            CATransaction.commit()
        }
    }

    private let holder = Holder()
    private let disposable: Disposable

    init(account: Account, peer: EnginePeer, side: CGFloat) {
        holder.side = side
        holder.addSublayer(holder.avatar)
        holder.avatar.contentsGravity = .resize
        let raw = peer._asPeer()
        let photo: PeerPhoto = .peer(raw, raw.smallProfileImage, raw.namePeerColor, TelegramUtilsHooks.shared.peerLetters(raw), nil, nil)
        let avatar = holder.avatar
        disposable = (peerAvatarImage(account: account, photo: photo, displayDimensions: NSMakeSize(side, side), scale: System.backingScale, font: .avatar(side / 3 + 3), genCap: true, synchronousLoad: false) |> deliverOnMainQueue).start(next: { image, _ in
            avatar.contents = image
        })
        holder.setNeedsLayout()
    }

    deinit {
        disposable.dispose()
    }

    var layer: CALayer { holder }

    func setPlayable(_ playable: Bool) {}
}

final class ChatHeaderMonoforumStickerMedia: LoomInlineMedia {
    private let sticker: InlineStickerItemLayer
    private let context: any AccountContextProtocol

    init(_ sticker: InlineStickerItemLayer, context: any AccountContextProtocol) {
        self.sticker = sticker
        self.context = context
        sticker.isPlayable = false
    }

    var layer: CALayer { sticker }

    func setPlayable(_ playable: Bool) {
        sticker.isPlayable = playable && sticker.superview != nil && !context.isLite(.emoji)
    }

    func hosted(in view: NSView?) {
        sticker.superview = view
        if view == nil { sticker.isPlayable = false }
    }
}

final class ChatHeaderMonoforumLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.monoforum" }

    private var items: [MonoforumItem] = []
    private var movable = (tabs: 0..<0, pinned: [Int64]())

    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        ChatHeaderMonoforumImages(context: chatInteraction.interactionContext, fallback: (chatInteraction.interactionContext as? LoomUIContextProviding)?.loomImages)
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        .record(["toggle": .string(""), "toggleW": .double(0), "toggleH": .double(0), "textY": .double(0), "tabs": .list([]), "selected": .int(-1), "movable": .list([.int(0), .int(0)])])
    }

    private var monoforumImages: ChatHeaderMonoforumImages? {
        images as? ChatHeaderMonoforumImages
    }

    func update(items: [MonoforumItem], selected: Int64?) {
        guard let images = monoforumImages else { return }
        self.items = items
        let first = ChatHeaderMonoforumLoom.firstTab(chatInteraction, selected: selected)
        let toggle = images.cached("toggle") { TelegramThemeHooks.shared.image(.iconMonoforumToggle).precomposed(theme.colors.text) }

        var buttons: [ChatHeaderClusterButton] = [ChatHeaderClusterButton(id: "toggle", image: toggle, label: "", value: "")]
        var tabs: [[String: Value]] = []
        var selectedIndex = first.selected ? 0 : -1
        tabs.append([
            "key": .string("0"),
            "spans": .list([.record(["text": .string(first.title)])]),
            "label": .string(first.title),
            "selected": .bool(first.selected),
            "left": .double(0),
            "right": .double(Double(ChatHeaderMonoforumLoom.insetSide)),
            "menu": .bool(false),
            "icon": .string(""),
            "iconW": .double(0),
            "iconH": .double(0),
        ])

        for (i, tab) in items.enumerated() {
            let isSelected = selected == tab.uniqueId
            if isSelected, selectedIndex < 0 {
                selectedIndex = i + 1
            }
            var spans: [Value] = []
            var rest = TINY_SPACE + tab.title
            switch tab.mediaItem(selected: isSelected) {
            case let .topic(fileId):
                if fileId == 0, let info = tab.item?.threadData?.info {
                    let file = ChatInterfaceHooks.shared.makeTopicIconFile(info.title, info.iconColor, tab.uniqueId == 1)
                    spans.append(.record(["text": .string(clown), "emoji": .string(images.topic(file, key: tab.uniqueId))]))
                } else {
                    spans.append(.record(["text": .string(clown), "emoji": .string(images.emoji(fileId))]))
                }
            case let .avatar(peer):
                spans.append(.record(["text": .string(clown), "emoji": .string(images.avatar(peer))]))
                rest = " " + rest
            default:
                rest = clown_space + tab.title
            }
            spans.append(.record(["text": .string(rest)]))

            var icon: CGImage?
            if let item = tab.item, let unreadCount = item.readCounters?.count, unreadCount > 0 {
                let count = Int(unreadCount)
                icon = images.cached("unread|\(count)|\(item.isMuted)") { ChatHeaderMonoforumLoom.unreadBadge(count: count, muted: item.isMuted) }
            } else if tab.item?.chatListIndex.pinningIndex != nil {
                icon = images.cached("pinned") { ChatHeaderMonoforumLoom.pinnedBadge() }
            }
            let iconId = "badge." + String(tab.uniqueId)
            if let icon {
                buttons.append(ChatHeaderClusterButton(id: iconId, image: icon, label: "", value: ""))
            }
            let size = icon?.backingSize ?? .zero
            tabs.append([
                "key": .string(String(tab.uniqueId)),
                "spans": .list(spans),
                "label": .string(tab.title),
                "selected": .bool(isSelected),
                "left": .double(Double(ChatHeaderMonoforumLoom.insetSide)),
                "right": .double(Double(ChatHeaderMonoforumLoom.insetSide)),
                "menu": .bool(tab.uniqueId >= 1),
                "icon": .string(icon == nil ? "" : iconId),
                "iconW": .double(Double(size.width)),
                "iconH": .double(Double(size.height)),
            ])
        }

        let names = images.icons.names(buttons)
        let byId = Dictionary(zip(buttons.map(\.id), names), uniquingKeysWith: { _, new in new })
        let tabValues: [Value] = tabs.map { tab in
            var tab = tab
            if case let .string(id)? = tab["icon"], !id.isEmpty {
                tab["icon"] = .string(byId[id] ?? "")
            }
            return .record(tab)
        }

        movable = ChatHeaderMonoforumLoom.movable(items)
        let toggleSize = toggle.backingSize
        push(.record([
            "toggle": .string(byId["toggle"] ?? ""),
            "toggleW": .double(Double(toggleSize.width)),
            "toggleH": .double(Double(toggleSize.height)),
            "textY": .double(Double(ChatHeaderMonoforumLoom.textY(ChatHeaderMonoforumLoom.lineHeight))),
            "tabs": .list(tabValues),
            "selected": .int(selectedIndex),
            "movable": .list([.int(movable.tabs.lowerBound), .int(movable.tabs.upperBound)]),
        ]))
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        switch action {
        case .toggleMonoforum:
            chatInteraction.toggleMonoforumState()
        case .selectMonoforum:
            guard let index = arguments.first?.asInt, index >= 0 else { return }
            if index == 0 {
                chatInteraction.updateChatLocationThread(nil)
            } else if index - 1 < items.count {
                let uniqueId = items[index - 1].uniqueId
                if uniqueId >= 0 {
                    chatInteraction.updateChatLocationThread(uniqueId == 0 ? nil : uniqueId)
                }
            }
        case .monoforumMenu:
            guard let index = arguments.first?.asInt, index >= 1, index - 1 < items.count,
                  items[index - 1].uniqueId >= 1, let event = menuEvent() else { return }
            let item = items[index - 1]
            _ = (chatInteraction.monoforumMenuItems(item) |> deliverOnMainQueue).start(next: { [weak self] menuItems in
                guard let self, !menuItems.isEmpty else { return }
                ContextMenu.show(items: menuItems, view: self.menuAnchor, event: event)
            })
        case .moveMonoforum:
            guard arguments.count == 2, let from = arguments[0].asInt, let to = arguments[1].asInt,
                  let moved = ChatHeaderMonoforumLoom.moved(movable.pinned, in: movable.tabs, from: from, to: to) else { return }
            movable.pinned = moved
            _ = chatInteraction.context.engine.peers.setForumChannelPinnedTopics(id: chatInteraction.peerId, threadIds: moved).start()
        default:
            break
        }
    }
}

import Cocoa
import TGUIKit
import TelegramTheme
import LocalAnimations
import TelegramContext
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import AvatarUI
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramUtils
import InlineStickerLayer
import ColorPalette

public enum LoomContextMenuRecords {
    public final class Picks {
        fileprivate var handlers: [Int: () -> Void] = [:]
        fileprivate var nextId = 0
        fileprivate let keepsIdsUnique: Bool

        public init(keepsIdsUnique: Bool = false) {
            self.keepsIdsUnique = keepsIdsUnique
        }

        public func pick(_ id: Value) {
            guard let index = id.asInt, let handler = handlers[index] else { return }
            handlers.removeAll()
            handler()
        }
    }

    public static func records(_ menu: ContextMenu, picks: Picks, color: NSColor) -> Value? {
        picks.handlers.removeAll()
        if !picks.keepsIdsUnique { picks.nextId = 0 }
        guard menu.topWindow == nil, menu.sideWindow == nil, menu.asyncItemsProvider == nil, menu.loadMore == nil else {
            return nil
        }
        func convert(_ items: [NSMenuItem]) -> [Value]? {
            let converted = items.map(record)
            return converted.contains(where: { $0 == nil }) ? nil : converted.compactMap { $0 }
        }
        func record(_ item: NSMenuItem) -> Value? {
            if item.isSeparatorItem {
                return .record(["title": .string(""), "separator": .bool(true)])
            }
            guard let item = item as? ContextMenuItem, item.image == nil, item.attributedTitle == nil, !item.locked, item.keyEquivalentValue == .none, item.isEnabled else {
                return nil
            }
            var fields: [String: Value] = [
                "title": .string(item.title),
                "destructive": .bool(item.itemMode == .destruct),
                "checked": .bool(item.state == .on),
            ]
            if let image = item.itemImage {
                guard let animated = image(color, item) as? AppMenuAnimatedImage else { return nil }
                fields["icon"] = .string(animated.sticker.rawValue)
            }
            if let submenu = item.submenu, !submenu.items.isEmpty {
                guard let children = convert(submenu.items) else { return nil }
                fields["items"] = .list(children)
            } else {
                let id = picks.nextId
                picks.nextId += 1
                picks.handlers[id] = item.handler ?? {}
                fields["id"] = .int(id)
            }
            return .record(LoomRecord(fields))
        }
        guard let items = convert(menu.items) else {
            picks.handlers.removeAll()
            return nil
        }
        return .list(items)
    }
}

final class ChatInputSendAsAvatars: LoomImageSource {
    private static let prefix = "chatSendAs:"
    private let account: Account
    private let fallback: LoomImageSource?
    private var peers: [PeerId: Peer] = [:]

    init(account: Account, fallback: LoomImageSource?) {
        self.account = account
        self.fallback = fallback
    }

    static func name(_ peerId: PeerId) -> String {
        prefix + String(peerId.toInt64())
    }

    func update(_ peer: Peer) {
        peers[peer.id] = peer
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(ChatInputSendAsAvatars.prefix) || fallback?.handles(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(ChatInputSendAsAvatars.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        guard let value = Int64(name.dropFirst(ChatInputSendAsAvatars.prefix.count)), let peer = peers[PeerId(value)] else {
            update(nil, false)
            return nil
        }
        let signal = peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, peer.displayLetters, nil, nil), displayDimensions: NSMakeSize(size.width * scale, size.height * scale), font: .avatar(14), genCap: true, synchronousLoad: false, disableForum: true) |> deliverOnMainQueue
        let disposable = signal.start(next: { image, _ in
            if let image { update(image, false) }
        })
        return LoomImageRequest { disposable.dispose() }
    }
}

final class ChatInputMenuLoomHost {
    private let bridge: InputDataUI.LoomContextMenuRecords
    private let avatars: ChatInputSendAsAvatars
    private var palette: (colors: ColorPalette, context: LoomUIContext)?
    let screen: LoomEmbeddedScreen

    init?(context: any AccountContextProtocol) {
        guard let provider = context as? LoomUIContextProviding else { return nil }
        let environment = provider.loomUI
        let avatars = ChatInputSendAsAvatars(account: context.account, fallback: provider.loomImages)
        let bridge = InputDataUI.LoomContextMenuRecords(icon: { item in
            (item.itemImage?(theme.colors.text, item) as? AppMenuAnimatedImage)?.localSticker.rawValue
        }, spans: { InputDataUI.LoomContextMenuRecords.spans($0, emoji: InlineStickerItem.loomEmojiId) }, custom: { [weak avatars] item in
            guard let item = item as? ContextSendAsMenuItem else { return nil }
            return ChatInputMenuLoomHost.sendAsData(item, avatars: avatars)
        })
        let libraries = LoomLibraries([LoomTelegramLibraries.chatInputMenu])
        libraries.implementAction("chatInputMenu.pick") { [weak bridge] args, _ in
            guard let id = args.first else { return }
            bridge?.pick(id)
        }
        libraries.implementAction("chatInputMenu.hover") { [weak bridge] args, _ in
            guard let id = args.first else { return }
            bridge?.hover(id)
        }
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.input.menu", bundle: .module), environment: environment, account: nil, frame: .zero, state: [:], libraries: libraries, images: nil) else { return nil }
        self.screen = screen
        self.bridge = bridge
        self.avatars = avatars
    }

    static func sendAsData(_ item: ContextSendAsMenuItem, avatars: ChatInputSendAsAvatars?) -> [String: Value] {
        let peer = item.peer.peer._asPeer()
        avatars?.update(peer)
        return [
            "title": .string(item.title),
            "sendAsAvatar": .string(ChatInputSendAsAvatars.name(peer.id)),
            "isUser": .bool(peer.isUser),
            "isGroup": .bool(peer.isGroup),
            "isSupergroup": .bool(peer.isSupergroup),
            "subscribers": item.peer.subscribers.map { .int(Int($0)) } ?? .null,
            "selected": .bool(item.isSelected),
            "requiresPremium": .bool(item.peer.isPremiumRequired),
            "isPremium": .bool(item.context.isPremium),
        ]
    }

    private func paletteContext(_ colors: ColorPalette) -> LoomUIContext? {
        if let palette, palette.colors == colors { return palette.context }
        guard let context = InputDataUIHooks.shared.loomEnvironment(theme.withUpdatedColors(colors))?.context else { return nil }
        palette = (colors, context)
        return context
    }

    static func convertible(_ menu: ContextMenu) -> Bool {
        guard !menu.contextItems.isEmpty, menu.maxHeight == 600, menu.sideWindow == nil, menu.asyncItemsProvider == nil, menu.loadMore == nil, menu.items.count == menu.contextItems.count else { return false }
        func plain(_ items: [ContextMenuItem]) -> Bool {
            !items.contains { item in
                if item.attributedTitle != nil { return true }
                guard let submenu = item.submenu else { return false }
                guard let context = submenu as? ContextMenu, submenu.items.count == context.contextItems.count else { return true }
                return !plain(context.contextItems)
            }
        }
        return plain(menu.contextItems)
    }

    func show(_ menu: ContextMenu, event: NSEvent, for anchor: NSView) -> Bool {
        guard let window = anchor.window, event.window === window, ChatInputMenuLoomHost.convertible(menu) else { return false }
        var options = LoomMenuOptions(menu, event: event, anchor: anchor)
        options.images = avatars
        if menu.presentation.colors != theme.colors {
            guard let context = paletteContext(menu.presentation.colors) else { return false }
            options.context = context
            options.style = LoomMenuDocument.style(menu.presentation)
        }
        guard let records = bridge.records(menu.contextItems) else { return false }
        let loomView = screen.view
        if loomView.superview !== anchor {
            loomView.removeFromSuperview()
            loomView.frame = .zero
            loomView.isHidden = true
            anchor.addSubview(loomView)
        }
        let screen = self.screen
        loomView.withMenu(options) {
            _ = screen.handle("menu", [records])
        }
        return true
    }
}

protocol ChatInputMenuAnchoring: AnyObject {
    var inputMenuInteraction: ChatInteraction { get }
}

public enum ChatInputMenuLoom {
    public static func present(_ menu: ContextMenu, event: NSEvent, for view: NSView) -> Bool {
        if let sendAs = view as? ChatInputSendAsView, let interaction = sendAs.menuInteraction {
            return interaction.presentInputMenu(menu, event: event, for: view)
        }
        guard let owner = sequence(first: view, next: { $0.superview }).dropFirst().lazy.compactMap({ $0 as? ChatInputMenuAnchoring }).first else { return false }
        return owner.inputMenuInteraction.presentInputMenu(menu, event: event, for: view)
    }
}

extension ChatInteraction {
    func presentInputMenu(_ menu: ContextMenu, event: NSEvent, for anchor: NSView) -> Bool {
        if inputMenuHost == nil {
            inputMenuHost = ChatInputMenuLoomHost(context: context)
        }
        return inputMenuHost?.show(menu, event: event, for: anchor) ?? false
    }

    func showInputMenu(_ menu: ContextMenu, event: NSEvent, for anchor: NSView) {
        if !presentInputMenu(menu, event: event, for: anchor) {
            AppMenu.show(menu: menu, event: event, for: anchor)
        }
    }
}

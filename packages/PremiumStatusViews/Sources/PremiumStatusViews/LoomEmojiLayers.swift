import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import InlineStickers
import TelegramUtils
import InputView
import LoomCore
import LoomUI
import InlineStickerLayer

public final class LoomEmojiStatusLayer: LoomHostedLayer {
    public static let prefix = "peerStatus:"

    private let content = CALayer()
    private let status = PremiumStatusLayer()
    private let context: any AccountContextProtocol
    private let account: Account?
    private var initialPeer: Peer?
    private weak var avatars: (any LoomPeerLookup)?
    private let peerId: PeerId
    private let left: Bool
    private var selected: Bool
    private let selectedFromName: Bool
    private var resolvedPeer: Peer?
    private let isBig: Bool
    private let color: NSColor?
    private let playTwice: Bool
    private let autoupdate: Bool
    private var resolved = false
    private let disposable = MetaDisposable()

    public static func make(_ element: Element, avatars: (any LoomPeerLookup)?, context: any AccountContextProtocol) -> LoomEmojiStatusLayer? {
        let name = element.style.image
        guard name.hasPrefix(prefix) else { return nil }
        let parts = name.dropFirst(prefix.count).split(separator: ":")
        guard let raw = parts.first.flatMap({ Int64($0) }) else { return nil }
        let fromName = parts.contains("selected")
        return LoomEmojiStatusLayer(PeerId(raw), left: parts.contains("left"), selected: fromName || element.style.value != 0, selectedFromName: fromName, avatars: avatars, context: context)
    }

    public convenience init(peer: Peer, account: Account, context: any AccountContextProtocol, isBig: Bool, selected: Bool, color: NSColor? = nil, playTwice: Bool = false, autoupdate: Bool = true) {
        self.init(peer.id, left: false, selected: selected, selectedFromName: selected, avatars: nil, context: context, account: account, initialPeer: peer, isBig: isBig, color: color, playTwice: playTwice, autoupdate: autoupdate)
    }

    private init(_ peerId: PeerId, left: Bool, selected: Bool, selectedFromName: Bool, avatars: (any LoomPeerLookup)?, context: any AccountContextProtocol, account: Account? = nil, initialPeer: Peer? = nil, isBig: Bool = false, color: NSColor? = nil, playTwice: Bool = false, autoupdate: Bool = true) {
        self.peerId = peerId
        self.left = left
        self.selected = selected
        self.selectedFromName = selectedFromName
        self.avatars = avatars
        self.context = context
        self.account = account
        self.initialPeer = initialPeer
        self.isBig = isBig
        self.color = color
        self.playTwice = playTwice
        self.autoupdate = autoupdate
        content.masksToBounds = false
        status.playsExternally = true
        content.addSublayer(status)
    }

    deinit {
        disposable.dispose()
    }

    public var layer: CALayer { content }

    public var playsMedia: Bool { true }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme _: LoomTheme) {
        let nextSelected = selectedFromName || element.style.value != 0
        if !resolved {
            resolved = true
            selected = nextSelected
            if let peer = initialPeer ?? avatars?.peer(peerId) {
                initialPeer = nil
                set(peer)
            } else {
                let postbox = (account ?? context.account).postbox
                disposable.set((postbox.loadedPeerWithId(peerId) |> deliverOnMainQueue).start(next: { [weak self] peer in
                    self?.set(peer)
                }))
            }
        } else if selected != nextSelected {
            selected = nextSelected
            if let peer = resolvedPeer {
                set(peer)
            }
        }
    }

    private func set(_ peer: Peer) {
        resolvedPeer = peer
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let contextAccount = context.account
        let account = self.account ?? contextAccount
        let inlinePacksContext = account.id == contextAccount.id ? context.inlinePacksContext : nil
        _ = PremiumStatusLayer.layer(peer, account: account, inlinePacksContext: inlinePacksContext, left: left, isSelected: selected, isBig: isBig, playTwice: playTwice, color: color, cached: status, animated: false, autoupdate: autoupdate)
        CATransaction.commit()
    }

    public func hosted(in view: NSView?) {
        status.visibilityView = view
    }

    public func setPlayable(_ playable: Bool) {
        status.setPlayable(playable)
    }
}

public final class LoomAnimatedEmoji: LoomInlineMedia {
    private let sticker: InlineStickerItemLayer

    public var layer: CALayer { sticker }

    private init(_ sticker: InlineStickerItemLayer) {
        self.sticker = sticker
    }

    public static func make(_ id: String, size: CGSize, tint: CGColor, context: any AccountContextProtocol, animated: Bool = true) -> LoomAnimatedEmoji? {
        guard let fileId = Int64(id), size.width > 0, size.height > 0 else { return nil }
        let color = NSColor(cgColor: tint) ?? theme.colors.text
        let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: TextInputTextCustomEmojiAttribute(fileId: fileId, file: nil, emoji: ""), size: size, playPolicy: animated ? .loop : .framesCount(1), textColor: color)
        sticker.isPlayable = false
        return LoomAnimatedEmoji(sticker)
    }

    public func setPlayable(_ playable: Bool) {
        sticker.isPlayable = playable && !TelegramUtilsHooks.shared.isLite(.emoji)
    }

    public func hosted(in view: NSView?) {
        sticker.superview = view
    }
}

import Cocoa
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputView
import LoomCore
import LoomUI
import LottiePlayer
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
        let tint: NSColor? = parts.first(where: { $0.hasPrefix("tint=") }).flatMap { spec in
            switch spec.dropFirst(5) {
            case "accent": return theme.colors.accent
            case "white": return .white
            case let value:
                guard case let .rgba(rgba)? = ColorRef(.string(String(value))) else { return nil }
                return NSColor(cgColor: LoomTheme.rgb(rgba >> 8, CGFloat(rgba & 255) / 255))
            }
        }
        return LoomEmojiStatusLayer(PeerId(raw), left: parts.contains("left"), selected: fromName || element.style.value != 0, selectedFromName: fromName, avatars: avatars, context: context, isBig: parts.contains("big"), color: tint, autoupdate: !parts.contains("static"))
    }

    public convenience init(peer: Peer, account: Account, context: any AccountContextProtocol, isBig: Bool, selected: Bool, color: NSColor? = nil, playTwice: Bool = false, autoupdate: Bool = true) {
        self.init(peer.id, left: false, selected: selected, selectedFromName: selected, avatars: nil, context: context, account: account, initialPeer: peer, isBig: isBig, color: color, playTwice: playTwice, autoupdate: autoupdate)
    }

    private init(_ peerId: PeerId, left: Bool, selected: Bool, selectedFromName: Bool, avatars: (any LoomPeerLookup)?, context: any AccountContextProtocol, account: Account? = nil, initialPeer: Peer? = nil, isBig: Bool = false, color: NSColor? = nil, playTwice: Bool = false, autoupdate: Bool = true) {
        (self.peerId, self.left, self.selected, self.selectedFromName, self.avatars, self.context) = (peerId, left, selected, selectedFromName, avatars, context)
        (self.account, self.initialPeer, self.isBig, self.color, self.playTwice, self.autoupdate) = (account, initialPeer, isBig, color, playTwice, autoupdate)
        content.addSublayer(status.layer)
    }

    deinit { disposable.dispose() }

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

    public func hosted(in view: NSView?) { status.visibilityView = view }
    public func setPlayable(_ playable: Bool) { status.setPlayable(playable) }
}

public final class LoomAnimatedEmoji: LoomInlineMedia, LoomHostedLayer {
    private let sticker: InlineStickerItemLayer
    private let canPlay: () -> Bool

    public var layer: CALayer { sticker }

    public var playsMedia: Bool { true }

    public init(_ sticker: InlineStickerItemLayer, respectsLiteMode: Bool = true) {
        self.sticker = sticker
        self.canPlay = { !respectsLiteMode || !TelegramUtilsHooks.shared.isLite(.emoji) }
        sticker.isPlayable = false
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}

    private init(emoji: TextInputTextCustomEmojiAttribute, size: CGSize, tint: CGColor, context: any AccountContextProtocol,
                 policy: LottiePlayPolicy, canPlay: @escaping () -> Bool) {
        let color = NSColor(cgColor: tint) ?? theme.colors.text
        sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                         emoji: emoji, size: size, playPolicy: policy, textColor: color)
        self.canPlay = canPlay
        sticker.isPlayable = false
    }

    public static func make(_ id: String, size: CGSize, tint: CGColor, context: any AccountContextProtocol, animated: Bool = true) -> LoomAnimatedEmoji? {
        guard let fileId = Int64(id), size.width > 0, size.height > 0 else { return nil }
        return LoomAnimatedEmoji(emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size, tint: tint, context: context,
                                 policy: animated ? .loop : .framesCount(1)) { !TelegramUtilsHooks.shared.isLite(.emoji) }
    }

    public static func still(fileId: Int64, file: TelegramMediaFile?, size: CGSize, tint: CGColor, context: any AccountContextProtocol) -> LoomAnimatedEmoji {
        let color = NSColor(cgColor: tint) ?? theme.colors.text
        if let file, file.fileId.id == fileId {
            return LoomAnimatedEmoji(InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: .framesCount(1), textColor: color), respectsLiteMode: false)
        }
        return LoomAnimatedEmoji(InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: clown), size: size, playPolicy: .framesCount(1), textColor: color), respectsLiteMode: false)
    }

    public static func make(_ item: InlineStickerItem, size: CGSize, tint: CGColor, context: any AccountContextProtocol) -> LoomAnimatedEmoji? {
        guard let emoji = item.customEmojiAttribute, size.width > 0, size.height > 0 else { return nil }
        return LoomAnimatedEmoji(emoji: emoji, size: size, tint: tint, context: context, policy: item.playPolicy ?? .loop) {
            [weak context] in context?.isLite(.emoji) == false
        }
    }

    public func setPlayable(_ playable: Bool) {
        sticker.isPlayable = playable && canPlay()
    }

    public func hosted(in view: NSView?) {
        sticker.superview = view
    }
}

public final class LoomStickerEffectLayer: LoomHostedLayer {
    private let player = LottieLayerPlayer(frame: .zero)
    private let engine: TelegramEngine
    private let file: TelegramMediaFile
    private let animation: TelegramMediaFile?
    private let finished: (() -> Void)?
    private var selected = false
    private let fetch = MetaDisposable()
    public var layer: CALayer { player.layer }

    public init(engine: TelegramEngine, file: TelegramMediaFile, animation: TelegramMediaFile? = nil, finished: (() -> Void)? = nil) {
        self.engine = engine
        self.file = file
        self.animation = animation
        self.finished = finished
    }

    deinit { fetch.dispose() }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, let resource = animation?.resource ?? file.premiumEffect?.resource else { return }
        let active = element.style.value != 0
        guard active != selected else { return }
        selected = active
        guard active else { return }
        let key = "_prem_effect_\((animation ?? file).fileId.id)"
        let signal: Signal<LottieAnimation?, NoError> = engine.resources.data(resource: EngineMediaResource(resource))
            |> filter(\.isComplete) |> take(1)
            |> map { data in
                data.read().map { LottieAnimation(compressed: $0, key: .init(key: .bundle(key), size: size, backingScale: Int(scale), mirror: false), cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd) }
            }
            |> deliverOnMainQueue
        fetch.set(signal.start(next: { [weak player, finished] animation in
            guard let animation else { finished?(); return }
            animation.triggerOn = (.last, { [weak player] in player?.set(nil); finished?() }, {})
            player?.set(animation, reset: true)
        }))
    }
}

public final class LoomInlineStickerHost: LoomHostedLayer {
    public let layer = CALayer()
    public var playsMedia: Bool { true }
    private let make: (CGSize, CGColor?) -> InlineStickerItemLayer?
    private var sticker: InlineStickerItemLayer?
    private var tint: CGColor?
    private var playable = false

    public init(make: @escaping (CGSize, CGColor?) -> InlineStickerItemLayer?) {
        self.make = make
    }

    public func setPlayable(_ playable: Bool) {
        self.playable = playable
        sticker?.isPlayable = playable
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let tint = element.style.foreground.flatMap { theme.colorOrNil($0) }
        guard size.width > 0, size.height > 0, tint != self.tint || sticker?.frame.size != size,
              let current = make(size, tint) else { return }
        self.tint = tint
        sticker?.removeFromSuperlayer()
        sticker = current
        layer.addSublayer(current)
        current.isPlayable = playable
    }
}

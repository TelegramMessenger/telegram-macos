import Colors
import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramUtils
import ChatInputText
import PlatformServices
import LoomCore
import LoomUI
import LottiePlayer
import InlineStickerLayer

public final class LoomEmojiStatusLayer: LoomSlotLayer {
    public static let prefix = "peerStatus:"

    private let content = SimpleLayer()
    private let status = PremiumStatusLayer()
    private let context: any AccountContextProtocol
    private let account: Account?
    private var initialPeer: EngineRawPeer?
    private weak var avatars: (any LoomPeerLookup)?
    private let peerId: EnginePeer.Id
    private let left: Bool
    private var selected: Bool
    private let selectedFromName: Bool
    private var resolvedPeer: EngineRawPeer?
    private let isBig: Bool
    private let color: PlatformColor?
    private let playTwice: Bool
    private let autoupdate: Bool
    private var resolved = false
    private let disposable = MetaDisposable()

    public static func make(_ element: any LoomMediaSlot, avatars: (any LoomPeerLookup)?, context: any AccountContextProtocol) -> LoomEmojiStatusLayer? {
        let name = element.image
        guard name.hasPrefix(prefix) else { return nil }
        let parts = name.dropFirst(prefix.count).split(separator: ":")
        guard let raw = parts.first.flatMap({ Int64($0) }) else { return nil }
        let fromName = parts.contains("selected")
        let tint: PlatformColor? = parts.first(where: { $0.hasPrefix("tint=") }).flatMap { spec in
            switch spec.dropFirst(5) {
            case "accent": return theme.colors.accent
            case "white": return .white
            case let value:
                guard case let .rgba(rgba)? = ColorRef(.string(String(value))) else { return nil }
                return PlatformColor(LoomTheme.rgb(rgba >> 8, CGFloat(rgba & 255) / 255))
            }
        }
        return LoomEmojiStatusLayer(EnginePeer.Id(raw), left: parts.contains("left"), selected: fromName || element.value != 0, selectedFromName: fromName, avatars: avatars, context: context, isBig: parts.contains("big"), color: tint, autoupdate: !parts.contains("static"))
    }

    public convenience init(peer: EngineRawPeer, account: Account, context: any AccountContextProtocol, isBig: Bool, selected: Bool, color: PlatformColor? = nil, playTwice: Bool = false, autoupdate: Bool = true) {
        self.init(peer.id, left: false, selected: selected, selectedFromName: selected, avatars: nil, context: context, account: account, initialPeer: peer, isBig: isBig, color: color, playTwice: playTwice, autoupdate: autoupdate)
    }

    private init(_ peerId: EnginePeer.Id, left: Bool, selected: Bool, selectedFromName: Bool, avatars: (any LoomPeerLookup)?, context: any AccountContextProtocol, account: Account? = nil, initialPeer: EngineRawPeer? = nil, isBig: Bool = false, color: PlatformColor? = nil, playTwice: Bool = false, autoupdate: Bool = true) {
        (self.peerId, self.left, self.selected, self.selectedFromName, self.avatars, self.context) = (peerId, left, selected, selectedFromName, avatars, context)
        (self.account, self.initialPeer, self.isBig, self.color, self.playTwice, self.autoupdate) = (account, initialPeer, isBig, color, playTwice, autoupdate)
        content.addSublayer(status.layer)
    }

    deinit { disposable.dispose() }

    public var nativeContent: LoomHostLayer { content }
    public var playsMedia: Bool { true }

    public func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme _: LoomTheme) {
        let nextSelected = selectedFromName || slot.value != 0
        if !resolved {
            resolved = true
            selected = nextSelected
            if let peer = initialPeer ?? avatars?.peer(peerId) {
                initialPeer = nil
                set(peer)
            } else {
                let engine = TelegramEngine(account: account ?? context.account)
                disposable.set((engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self] peer in
                    if let peer { self?.set(peer._asPeer()) }
                }))
            }
        } else if selected != nextSelected {
            selected = nextSelected
            if let peer = resolvedPeer {
                set(peer)
            }
        }
    }

    private func set(_ peer: EngineRawPeer) {
        resolvedPeer = peer
        let contextAccount = context.account
        let account = self.account ?? contextAccount
        let inlinePacksContext = account.id == contextAccount.id ? context.inlinePacksContext : nil
        withoutLayerActions {
            _ = PremiumStatusLayer.layer(peer, account: account, inlinePacksContext: inlinePacksContext, left: left, isSelected: selected, isBig: isBig, playTwice: playTwice, color: color, cached: status, animated: false, autoupdate: autoupdate)
        }
    }

    public func attached(to host: LoomHost?) { status.visibilityView = host as? PlatformHost }
    public func setPlayable(_ playable: Bool) { status.setPlayable(playable) }
}

public final class LoomAnimatedEmoji: LoomHostedArtwork {
    private let sticker: InlineStickerItemLayer
    private let canPlay: () -> Bool

    public init(_ sticker: InlineStickerItemLayer, canPlay: @escaping () -> Bool) {
        (self.sticker, self.canPlay) = (sticker, canPlay)
        super.init(sticker)
        sticker.isPlayable = false
    }

    public convenience init(_ sticker: InlineStickerItemLayer, respectsLiteMode: Bool = true) {
        self.init(sticker) { !respectsLiteMode || !isLite(.emoji) }
    }

    private convenience init(emoji: TextInputTextCustomEmojiAttribute, size: CGSize, tint: LoomColor, context: any AccountContextProtocol,
                             policy: LottiePlayPolicy, canPlay: @escaping () -> Bool) {
        self.init(InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: size,
                                         playPolicy: policy, textColor: PlatformColor(tint)), canPlay: canPlay)
    }

    public static func make(_ id: String, size: CGSize, tint: LoomColor, context: any AccountContextProtocol, animated: Bool = true) -> LoomAnimatedEmoji? {
        guard let fileId = Int64(id), size.width > 0, size.height > 0 else { return nil }
        return LoomAnimatedEmoji(emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size, tint: tint, context: context,
                                 policy: animated ? .loop : .framesCount(1)) { !isLite(.emoji) }
    }

    public static func still(fileId: Int64, file: TelegramMediaFile?, size: CGSize, tint: LoomColor, context: any AccountContextProtocol) -> LoomAnimatedEmoji {
        let color = PlatformColor(tint)
        if let file, file.fileId.id == fileId {
            return LoomAnimatedEmoji(InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: .framesCount(1), textColor: color), respectsLiteMode: false)
        }
        return LoomAnimatedEmoji(InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: clown), size: size, playPolicy: .framesCount(1), textColor: color), respectsLiteMode: false)
    }

    public static func make(_ item: InlineStickerItem, size: CGSize, tint: LoomColor, context: any AccountContextProtocol) -> LoomAnimatedEmoji? {
        guard let emoji = item.customEmojiAttribute, size.width > 0, size.height > 0 else { return nil }
        return LoomAnimatedEmoji(emoji: emoji, size: size, tint: tint, context: context, policy: item.playPolicy ?? .loop) {
            [weak context] in context?.isLite(.emoji) == false
        }
    }

    public override func playbackChanged() { sticker.isPlayable = isPlayable && canPlay() }
    public override func hostChanged() { sticker.superview = host as? PlatformHost }
}

public final class LoomStickerOverlay: LoomOverlayEffect, LoomNativeContentProvider {
    private let sticker: InlineStickerItemLayer
    private let playsOnce: Bool
    public var nativeContent: LoomHostLayer { sticker }

    public init(_ fileId: Int64, file: TelegramMediaFile? = nil, size: CGSize, over host: PlatformHost?, context: any AccountContextProtocol) {
        sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: file, emoji: ""), size: size)
        playsOnce = false
        sticker.superview = host
    }

    public init(once file: TelegramMediaFile, size: CGSize, over host: PlatformHost?, context: any AccountContextProtocol) {
        sticker = InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: .playCount(1))
        playsOnce = true
        sticker.superview = host
    }

    public func play(finished: @escaping () -> Void) {
        guard playsOnce else { return }
        sticker.triggerOnState = (.finished, { _ in finished() })
        sticker.isPlayable = true
    }
}

public final class LoomStickerEffectLayer: LoomSlotLayer {
    private let player = LottieLayerPlayer(frame: .zero)
    private let engine: TelegramEngine
    private let file: TelegramMediaFile
    private let animation: TelegramMediaFile?
    private let finished: (() -> Void)?
    private var selected = false
    private let fetch = MetaDisposable()
    public var nativeContent: LoomHostLayer { player.layer }

    public init(engine: TelegramEngine, file: TelegramMediaFile, animation: TelegramMediaFile? = nil, finished: (() -> Void)? = nil) {
        self.engine = engine
        self.file = file
        self.animation = animation
        self.finished = finished
    }

    deinit { fetch.dispose() }

    public func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, let resource = animation?.resource ?? file.premiumEffect?.resource else { return }
        let active = slot.value != 0
        guard active != selected else { return }
        selected = active
        guard active else { return }
        let key = "_prem_effect_\((animation ?? file).fileId.id)"
        let signal: Signal<LottieAnimation?, NoError> = engine.resources.data(resource: EngineMediaResource(resource))
            |> filter(\.isComplete) |> take(1)
            |> map { data in
                data.read().map { LottieAnimation(compressed: $0, key: .init(key: .bundle(key), size: size, backingScale: scale.animationScale, mirror: false), cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd) }
            }
            |> deliverOnMainQueue
        fetch.set(signal.start(next: { [weak player, finished] animation in
            guard let animation else { finished?(); return }
            animation.triggerOn = (.last, { [weak player] in player?.set(nil); finished?() }, {})
            player?.set(animation, reset: true)
        }))
    }
}

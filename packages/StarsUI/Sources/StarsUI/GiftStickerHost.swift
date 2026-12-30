import InputDataUI
import Foundation
import PlatformServices; import FoundationUtils
import TelegramCore
import SwiftSignalKit
import TelegramTheme
import Localization
import TelegramContext
import InlineStickerLayer
import TelegramUtils
import TelegramMedia
import CurrencyFormat
import UniqueGiftBackground
import LoomCore
import LoomTelegramAPI
import LoomUI
import LoomTelegram
import TelegramEngineBackend

public final class GiftCardsLoom: LoomScreenLibrary, LoomPageBackend {
    private weak var context: (any AccountContextProtocol)?
    private var cards: [String: (file: TelegramMediaFile?, peer: EnginePeer?)] = [:]
    private var inventory: ProfileGiftsContext?
    var profileGifts: [String: ProfileGiftsContext.State.StarGift] = [:]
    private let records = GiftRecordCache()

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case let .inventory(peer) = read.fields, let context, let id = backend.peerId(peer) else { return nil }
        let inventory = ProfileGiftsContext(account: context.account, peerId: id, filter: LoomAppDataAccountBackend.filters.values.reduce([]) { $0.union($1) })
        self.inventory = inventory
        let subscription = (inventory.state |> deliverOnMainQueue).startStrict(next: { [weak self, weak context] state in
            guard let self, let context else { return }
            let rows = state.filteredGifts.compactMap { gift -> Value? in
                guard let reference = gift.reference else { return nil }
                let key = String(describing: reference)
                self.profileGifts[key] = gift
                guard case var .record(record) = self.record(.initialize(gift, context: context, selected: false), key: key) else { return nil }
                record["collectionIds"] = gift.collectionIds.map { .list($0.map { .int(Int($0)) }) } ?? .null
                return .record(record)
            }
            let flags = LoomAppDataAccountBackend.filters.mapValues { Value.bool(state.filter.contains($0)) }
            emit(LoomAppDataUpdate(["ready": true, "loading": .bool(state.dataState == .loading), "gifts": .list(rows), "sorting": .string(state.sorting == .value ? "value" : "date"), "filter": .record(flags)]))
        })
        return { [weak self] in
            subscription.dispose()
            if self?.inventory === inventory { self?.inventory = nil }
        }
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case .loadInventory, .sortInventory, .filterInventory:
            if let inventory { LoomAppDataAccountBackend.arrange(inventory, action) }
            return true
        default: return false
        }
    }
    private let senders: (any LoomPeerAvatarSource)?
    private let backdrops: UniqueGiftLoomImages
    private var palette: (theme: TelegramPresentationTheme, value: Value)?

    public init(context: any AccountContextProtocol, fallback: LoomImageSource? = nil, profileGrid: Bool = false) {
        self.context = context
        senders = profileGrid ? LoomPeerAvatars.make(account: context.account, fallback: fallback, placeholderFont: { _ in .avatar(8) }) : nil
        self.backdrops = UniqueGiftLoomImages(context: context, fallback: senders ?? fallback)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) { (screen.layers, screen.images) = (layers, images) }

    public func reset() {
        cards = [:]
        records.removeAll()
        senders?.replacePeers([EnginePeer]().map { $0._asPeer() })
    }

    public func record<Input: Equatable>(key: String, input: Input, build: () -> Value) -> Value {
        records.value(key, input: input, environment: GiftRecordCache.Environment(theme: theme, language: appCurrentLanguage, liquidGlass: Platform.current.glass.enabled), build: build)
    }

    public func keep(_ keys: Set<String>) {
        records.keep(keys)
        if cards.keys.contains(where: { !keys.contains($0) }) { cards = cards.filter { keys.contains($0.key) } }
        senders?.replacePeers(cards.values.compactMap { $0.peer?._asPeer() })
    }

    private struct CardFields: Encodable {
        let asset, key, id, giftId, decimal, grouping: String
        let liquid, media, animated, payment, market, bare, profile, preview, transfer, grid: Bool
        let scale: Double
        let now: Int
        var surface, title, emoji, backdropKey, glassTint, sender, senderAvatar: String?
        var toggle, upgrade, resale, unavailable, auction, soldOut, premiumOnly, tonOnly, onchain, saved, pinned: Bool?
        var total, minResale, stars, perUser, auctionStart, lockDate, number, resellStars, nanotons, collectibleOuter: Int?
    }

    public func uniqueRecord(_ unique: StarGift.UniqueGift, showNumber: Bool, key: String) -> Value {
        record(.initialize(unique, showNumber: showNumber), key: key)
    }

    public func record(_ option: GiftCardAsset, key: String, surface: LoomColor? = nil) -> Value {
        cards[key] = (option.file, option.peer)
        var fields = CardFields(asset: key, key: key, id: "gift." + key, giftId: option.gift.map { String($0.id) } ?? key,
                                decimal: walletDecimalSeparator, grouping: walletGroupingSeparator, liquid: Platform.current.glass.enabled,
                                media: option.file != nil, animated: option.file?.isAnimatedSticker == true, payment: option.payment != nil, market: option.nativeStarUniqueGift != nil,
                                bare: option.nativeStarUniqueGift != nil && !option.showNumber, profile: option.nativeProfileGift != nil,
                                preview: option.preview, transfer: option.transferable, grid: option.profileGrid,
                                scale: Double(System.backingScale), now: Int(Date().timeIntervalSince1970))
        fields.surface = surface.flatMap(LoomColorHex.clampedSRGB)
        fields.toggle = option.selected
        if let generic = option.gift?.generic {
            fields.title = generic.title
            fields.emoji = generic.file.accessibilityEmoji
            fields.upgrade = generic.upgradeStars != nil
            if let availability = generic.availability {
                fields.total = Int(availability.total)
                fields.resale = availability.resale > 0
                fields.unavailable = availability.remains == 0
                fields.minResale = availability.minResaleStars.map { Int($0) }
            }
            if let star = option.nativeStarGift {
                fields.stars = option.preview ? 0 : Int(star.price)
                fields.auction = generic.isAuction
                fields.soldOut = generic.soldOut != nil
                fields.premiumOnly = generic.flags.contains(.requiresPremium)
                fields.perUser = generic.perUserLimit.map { Int($0.remains) }
                fields.auctionStart = generic.auctionStartDate.map { Int($0) }
                fields.lockDate = generic.lockedUntilDate.map { Int($0) }
            }
        }
        if let gift = option.gift, let unique = gift.unique {
            fields.title = unique.title
            fields.number = Int(unique.number)
            fields.collectibleOuter = unique.attributes.lazy.compactMap { attribute -> Int? in
                if case let .backdrop(_, _, _, outer, _, _, _) = attribute { return Int(UInt32(bitPattern: outer) & 0xffffff) }
                return nil
            }.first
            if let backdrop = UniqueGiftBackgroundContent(gift: unique) {
                fields.backdropKey = backdrops.register(backdrop)
                fields.glassTint = LoomColorHex.clampedSRGB(PlatformColor(rgb: backdrop.colors.center).blended(withFraction: 0.35, of: PlatformColor(rgb: backdrop.colors.edge)).withAlphaComponent(0.85))
            }
            let listed = option.nativeProfileGift != nil || option.nativeStarUniqueGift != nil
            fields.tonOnly = listed && unique.resellForTonOnly
            if let context, option.nativeProfileGift != nil || option.showNumber {
                fields.resellStars = unique.resellStars(context).map { Int($0.amount.value) }
            }
            if option.nativeStarUniqueGift != nil, option.showNumber {
                fields.onchain = unique.isListedOnchain
                fields.nanotons = unique.resell(.ton).map { Int($0.amount.value) }
            }
        }
        if let profile = option.nativeProfileGift {
            fields.saved = profile.savedToProfile
            fields.pinned = profile.pinnedToTop
            fields.senderAvatar = option.peer.map { LoomPeerAvatars.name($0.id) }
            fields.sender = option.peer.map { $0._asPeer().displayTitle }
        }
        guard case let .record(record) = (try? LoomValueEncoder.encode(fields)) ?? .null else { return .null }
        return .record(record.merging(["palette": currentPalette()]))
    }

    private func currentPalette() -> Value {
        if let palette, palette.theme === theme {
            return palette.value
        }
        let colors = theme.colors
        let value: Value = .record([
            "dark": .bool(colors.isDark),
            "accent": .string(LoomColorHex.clampedSRGB(colors.accent)),
            "background": .string(LoomColorHex.clampedSRGB(colors.background)),
            "text": .string(LoomColorHex.clampedSRGB(colors.text)),
            "filter": .record(["saturation": .double(theme.contentFilter.saturation), "tint": theme.contentFilter.tint.map { .int(Int($0)) } ?? .null]),
        ])
        palette = (theme, value)
        return value
    }

    static func prepareGrid(_ modal: LoomScreenModal) {
        guard let view = modal.screen.loomView else { return }
        view.pacesHostedStartsWhileScrolling = true
        view.prioritizesScrollFrames = true
    }
    public var layers: LoomHostedLayerFactory { layers(stillPolicy: .framesCount(2)) }
    var gridLayers: LoomHostedLayerFactory { layers(stillPolicy: .framesCount(1)) }
    private func layers(stillPolicy: LottiePlayPolicy) -> LoomHostedLayerFactory {
        GiftStickerHost.layers(context, stillPolicy: stillPolicy) { [weak self] in self?.cards[$0]?.file }
    }

    public var images: LoomImageSource {
        GiftLoomImages(owner: self, fallback: backdrops, handles: { $0.handles($1) },
                       load: { $0.image($1, size: $2, update: $3) },
                       inlineMedia: { $0.inlineMarker($1, size: $2) })
    }

    private func inlineMarker(_ id: String, size: CGSize) -> LoomInlineMedia? {
        guard id.hasPrefix(Self.starPrefix), size.width > 10, let context, let tint = Self.hexColor(id.dropFirst(Self.starPrefix.count)) else { return nil }
        let file = starsBundleStickerFile("star_currency_mono")
        let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                             tintedEmoji: file, size: size, playPolicy: .loop, tint: tint)
        return LoomAnimatedEmoji(sticker)
    }

    fileprivate func image(_ name: String, size: CGSize, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        let prefix = "emoji:" + Self.starPrefix
        guard name.hasPrefix(prefix), let context, let tint = Self.hexColor(name.dropFirst(prefix.count)) else { return nil }
        let file = starsBundleStickerFile("star_currency_mono")
        let holder = InlineStickerItemLayer(account: context.account, inlinePacksContext: nil, tintedEmoji: file, size: size, playPolicy: .loop, tint: tint, contentDidUpdate: { image in
            update(image, false)
        })
        return playingStickerRequest(holder)
    }

    fileprivate func handles(_ name: String) -> Bool { name.hasPrefix("emoji:" + Self.starPrefix) }

    private static let starPrefix = "giftStar."

    static func hexColor(_ hex: Substring) -> LoomColor? {
        LoomSkinMenuStyle.color("#" + hex)
    }
}

final class GiftLoomImages<Owner: AnyObject>: LoomLayeredImageSource {
    private(set) weak var owner: Owner?
    let fallback: LoomImageSource?
    private let handlesImage: (Owner, String) -> Bool
    private let loadImage: (Owner, String, CGSize, @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest?
    private let makeInlineMedia: (Owner, String, CGSize) -> LoomInlineMedia?

    init(owner: Owner, fallback: LoomImageSource?, handles: @escaping (Owner, String) -> Bool, load: @escaping (Owner, String, CGSize, @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest?,
         inlineMedia: @escaping (Owner, String, CGSize) -> LoomInlineMedia? = { _, _, _ in nil }) {
        self.owner = owner
        self.fallback = fallback
        self.handlesImage = handles
        self.loadImage = load
        self.makeInlineMedia = inlineMedia
    }

    func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        if let owner, let media = makeInlineMedia(owner, id, size) { return media }
        return fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func owns(_ name: String) -> Bool { owner.map { handlesImage($0, name) } == true }
    func ownSize(_ name: String, scale: CGFloat) -> CGSize? { nil }

    func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        owner.flatMap { loadImage($0, name, size, update) }
    }
}

public final class GiftStickerHost: LoomHostedPlaybackLayer, LoomSlotLayer {
    static func layers(_ context: (any AccountContextProtocol)?, stillPolicy: LottiePlayPolicy = .framesCount(2), file: @escaping (String) -> TelegramMediaFile?) -> LoomHostedLayerFactory {
        { [weak context] element in
            let name = element.style.image
            let once = name.hasPrefix("giftStickerOnce:")
            let end = name.hasPrefix("giftStickerEnd:")
            let prefix = once ? "giftStickerOnce:" : end ? "giftStickerEnd:" : "giftSticker:"
            guard name.hasPrefix(prefix), let context, let asset = file(String(name.dropFirst(prefix.count))) else { return nil }
            return GiftStickerHost(account: context.account, file: asset, playPolicy: once ? .onceEnd : end ? .toEnd(from: .max) : stillPolicy)
        }
    }

    public let nativeContent: LoomHostLayer = SimpleLayer()
    private let account: Account
    private var file: TelegramMediaFile?
    private let playPolicy: LottiePlayPolicy
    private var sticker: InlineStickerItemLayer?
    private var placeholder: StickerShimmer?
    private weak var view: PlatformHost? { didSet { sticker?.superview = view } }
    private var didReportReady = false
    private var model: (() -> TelegramMediaFile?)?
    private var reportsLoaded = false
    public var onPlaybackEvent: ((Value) -> Void)?

    public func attached(to view: LoomHost?) { self.view = view as? PlatformHost }

    public init(account: Account, file: TelegramMediaFile?, playPolicy: LottiePlayPolicy) {
        self.account = account
        self.file = file
        self.playPolicy = playPolicy
    }

    convenience init(account: Account, reportsLoaded: Bool = false, model: @escaping () -> TelegramMediaFile?) {
        self.init(account: account, file: nil, playPolicy: .loop)
        self.model = model
        self.reportsLoaded = reportsLoaded
    }

    public func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        let file = model == nil ? self.file : model?()
        let sameFile = self.file?.fileId == file?.fileId
        self.file = file
        guard let file, size.width > 0, size.height > 0 else {
            if !sameFile || file == nil {
                sticker?.removeFromSuperlayer()
                sticker = nil
                removePlaceholder()
            }
            return
        }
        guard !sameFile || sticker?.frame.size != size else { return }
        sticker?.removeFromSuperlayer()
        let still = playPolicy == .framesCount(1)
        let current = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: playPolicy, shimmerColor: still ? .init() : .init(color: .clear))
        current.superview = view
        current.frame = CGRect(origin: .zero, size: size)
        layer.addSublayer(current)
        sticker = current
        if still { return }
        didReportReady = false
        current.triggerNextState = { [weak current, weak self] state in
            current?.ignorePreview = true
            if state == .playing {
                self?.removePlaceholder()
                if let current, self?.sticker === current { self?.reportReady() }
            }
        }
        current.isPlayable = true
        if current.contents == nil && current.playerState != .playing {
            showPlaceholder(file: file, size: size)
            current.contentDidUpdate = { [weak self, weak current] image in
                guard let self, self.placeholder != nil, GiftStickerAlphaProbe.drawsSomething(PlatformImage(image)) else { return }
                self.removePlaceholder()
                current?.contentDidUpdate = nil
                if let current, self.sticker === current { self.reportReady() }
            }
        } else {
            removePlaceholder()
            reportReady()
        }
    }

    private func reportReady() {
        guard reportsLoaded, !didReportReady, onPlaybackEvent != nil else { return }
        didReportReady = true
        DispatchQueue.main.async { [weak self] in
            self?.onPlaybackEvent?(LoomMediaPlaybackEvent.loaded(frames: 0))
        }
    }

    private func showPlaceholder(file: TelegramMediaFile, size: CGSize) {
        let current = placeholder ?? StickerShimmer()
        current.update(backgroundColor: nil, data: file.immediateThumbnailData, size: size, imageSize: CGSize(width: 512, height: 512), gift: true)
        if let shimmer = current.host?.layer {
            withoutLayerActions {
                if shimmer.superlayer !== layer { layer.insertSublayer(shimmer, at: 0) }
                shimmer.position = .zero
            }
        }
        placeholder = current
    }

    private func removePlaceholder() {
        placeholder?.remove()
        placeholder = nil
    }
}

import InputDataUI
import LoomAppKit
import Foundation
import PlatformServices; import FoundationUtils
import TelegramCore
import Postbox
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
import LoomUI
import LoomTelegram

public final class GiftCardsLoom {
    private struct Card {
        let file: TelegramMediaFile?
        let peer: EnginePeer?
    }

    private weak var context: (any AccountContextProtocol)?
    private var cards: [String: Card] = [:]
    var profileGifts: [String: ProfileGiftsContext.State.StarGift] = [:]
    public static func profileCard(images: LoomImageSource?, context: any AccountContextProtocol) -> ((String, ProfileGiftsContext.State.StarGift) -> Value)? {
        guard let cards = (images as? GiftLoomImages<GiftCardsLoom>)?.owner else { return nil }
        return { [weak cards, weak context] key, gift in
            guard let cards, let context else { return .null }
            cards.profileGifts[key] = gift
            return cards.record(.initialize(gift, context: context, selected: false), key: key)
        }
    }
    private let records = GiftRecordCache()
    private let senders: (any LoomPeerAvatarSource)?
    private let backdrops: UniqueGiftLoomImages
    private var palette: (theme: TelegramPresentationTheme, value: Value)?

    public init(context: any AccountContextProtocol, fallback: LoomImageSource? = nil, profileGrid: Bool = false) {
        self.context = context
        senders = profileGrid ? LoomPeerAvatars.make(account: context.account, fallback: fallback, placeholderFont: { _ in .avatar(8) }) : nil
        self.backdrops = UniqueGiftLoomImages(context: context, fallback: senders ?? fallback)
    }

    public func reset() {
        cards = [:]
        records.removeAll()
        senders?.replacePeers([Peer]())
    }

    public func record<Input: Equatable>(key: String, input: Input, build: () -> Value) -> Value {
        records.value(key, input: input, environment: GiftRecordCache.Environment(theme: theme, language: appCurrentLanguage, liquidGlass: System.liquidGlass), build: build)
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

    public func record(_ option: GiftCardAsset, key: String, surface: CGColor? = nil) -> Value {
        cards[key] = Card(file: option.file, peer: option.peer)
        var fields = CardFields(asset: key, key: key, id: "gift." + key, giftId: option.gift.map { String($0.id) } ?? key,
                                decimal: walletDecimalSeparator, grouping: walletGroupingSeparator, liquid: System.liquidGlass,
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
            if let backdrop = UniqueGiftBackgroundContent(gift: gift) {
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

    public var layers: LoomHostedLayerFactory {
        GiftStickerHost.layers(context) { [weak self] in self?.cards[$0]?.file }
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

    fileprivate func image(_ name: String, size: CGSize, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let prefix = "emoji:" + Self.starPrefix
        guard name.hasPrefix(prefix), let context, let tint = Self.hexColor(name.dropFirst(prefix.count)) else { return nil }
        let file = starsBundleStickerFile("star_currency_mono")
        let holder = InlineStickerItemLayer(account: context.account, inlinePacksContext: nil, tintedEmoji: file, size: size, playPolicy: .loop, tint: tint, contentDidUpdate: { image in
            update(image, false)
        })
        return playingStickerRequest(holder)
    }

    fileprivate func handles(_ name: String) -> Bool {
        name.hasPrefix("emoji:" + Self.starPrefix)
    }

    private static let starPrefix = "giftStar."

    static func hexColor(_ hex: Substring) -> CGColor? {
        guard let rgba = UInt32(hex, radix: 16) else { return nil }
        let channel: (UInt32) -> CGFloat = { CGFloat((rgba >> $0) & 0xff) / 255 }; return CGColorSpace(name: CGColorSpace.sRGB).flatMap { CGColor(colorSpace: $0, components: [channel(24), channel(16), channel(8), channel(0)]) }
    }
}

final class GiftLoomImages<Owner: AnyObject>: LoomImageSource {
    private(set) weak var owner: Owner?
    private let fallback: LoomImageSource?
    private let handlesImage: (Owner, String) -> Bool
    private let loadImage: (Owner, String, CGSize, @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest?
    private let makeInlineMedia: (Owner, String, CGSize) -> LoomInlineMedia?

    init(owner: Owner, fallback: LoomImageSource?, handles: @escaping (Owner, String) -> Bool, load: @escaping (Owner, String, CGSize, @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest?,
         inlineMedia: @escaping (Owner, String, CGSize) -> LoomInlineMedia? = { _, _, _ in nil }) {
        self.owner = owner
        self.fallback = fallback
        self.handlesImage = handles
        self.loadImage = load
        self.makeInlineMedia = inlineMedia
    }

    private func handlesLocalImage(_ name: String) -> Bool {
        guard let owner else { return false }
        return handlesImage(owner, name)
    }

    func handles(_ name: String) -> Bool {
        handlesLocalImage(name) || fallback?.handles(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        if let owner, let media = makeInlineMedia(owner, id, size) { return media }
        return fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func appliesTransforms(_ name: String) -> Bool {
        !handlesLocalImage(name) && fallback?.appliesTransforms(name) == true
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        handlesLocalImage(name) ? nil : fallback?.imageSize(name, scale: scale)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if let owner, handlesImage(owner, name) { return loadImage(owner, name, size, update) }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if let owner, handlesImage(owner, name) { return loadImage(owner, name, size, update) }
        guard let fallback else { return nil }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }
}

public final class GiftStickerHost: LoomHostedPlaybackLayer, LoomLayerProvider {
    static func layers(_ context: (any AccountContextProtocol)?, file: @escaping (String) -> TelegramMediaFile?) -> LoomHostedLayerFactory {
        { [weak context] element in
            let name = element.style.image
            let once = name.hasPrefix("giftStickerOnce:")
            let end = name.hasPrefix("giftStickerEnd:")
            let prefix = once ? "giftStickerOnce:" : end ? "giftStickerEnd:" : "giftSticker:"
            guard name.hasPrefix(prefix), let context, let asset = file(String(name.dropFirst(prefix.count))) else { return nil }
            return GiftStickerHost(account: context.account, file: asset, playPolicy: once ? .onceEnd : end ? .toEnd(from: .max) : .framesCount(2))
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

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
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
        let current = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: playPolicy, shimmerColor: .init(color: .clear, circle: false))
        current.superview = view as? PlatformHost
        didReportReady = false
        current.triggerNextState = { [weak current, weak self] state in
            current?.ignorePreview = true
            if state == .playing {
                self?.removePlaceholder()
                if let current, self?.sticker === current { self?.reportReady() }
            }
        }
        current.frame = CGRect(origin: .zero, size: size)
        current.isPlayable = true
        layer.addSublayer(current)
        sticker = current
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: file.dimensions?.size.aspectFitted(size) ?? size, boundingSize: size)
        var cached: TransformImageResult?
        _ = cachedMedia(media: file, arguments: arguments, scale: System.backingScale).start(next: { cached = $0 })
        if cached?.image == nil && current.playerState != .playing {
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
        guard !didReportReady, onPlaybackEvent != nil else { return }
        didReportReady = true
        guard reportsLoaded else { return }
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

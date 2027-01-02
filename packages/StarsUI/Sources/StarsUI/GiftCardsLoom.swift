import InputDataUI
import Foundation
import PlatformServices; import FoundationUtils
import TelegramCore
import SwiftSignalKit
import TelegramTheme
import Localization
import TelegramContext
import TelegramUtils
import TelegramMedia
import TelegramMediaResources
import CurrencyFormat
import FeatureNavigation
import LoomApp
import LoomTelegramAPI
import LoomTelegram
import TelegramEngineBackend

public final class GiftCardsLoom: LoomScreenLibrary, LoomPageBackend {
    private weak var context: (any AccountContextProtocol)?
    private var cards: [String: (frame: EmojiFrameRegistration?, peer: EnginePeer?)] = [:]
    private var inventory: ProfileGiftsContext?
    var profileGifts: [String: ProfileGiftsContext.State.StarGift] = [:]
    private var records: [String: (
        input: Any,
        theme: TelegramPresentationTheme,
        language: TelegramLocalization,
        liquidGlass: Bool,
        value: Value
    )] = [:]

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

    public func bind(_ screen: inout LoomScreenConfiguration) { screen.images = images }

    public func reset() {
        cards = [:]
        records.removeAll()
        senders?.replacePeers([EnginePeer]().map { $0._asPeer() })
    }

    public func record<Input: Equatable>(key: String, input: Input, build: () -> Value) -> Value {
        let presentation = theme
        let language = appCurrentLanguage
        let glass = Platform.current.glass.enabled
        if let entry = records[key], entry.theme === presentation, entry.language === language,
           entry.liquidGlass == glass, let previous = entry.input as? Input, previous == input {
            return entry.value
        }
        let value = build()
        records[key] = (input, presentation, language, glass, value)
        return value
    }

    public func keep(_ keys: Set<String>) {
        for key in records.keys.filter({ !keys.contains($0) }) {
            records.removeValue(forKey: key)
        }
        if cards.keys.contains(where: { !keys.contains($0) }) { cards = cards.filter { keys.contains($0.key) } }
        senders?.replacePeers(cards.values.compactMap { $0.peer?._asPeer() })
    }

    private struct CardFields: Encodable {
        let asset, model, key, id, giftId, decimal, grouping: String
        let liquid, animated, payment, market, bare, profile, preview, transfer, grid: Bool
        let scale: Double
        let now: Int
        var surface, title, emoji, backdropKey, glassTint, sender, senderAvatar: String?
        var toggle, upgrade, resale, unavailable, auction, soldOut, premiumOnly, tonOnly, onchain, saved, pinned: Bool?
        var total, minResale, stars, perUser, auctionStart, lockDate, number, resellStars, nanotons, collectibleOuter: Int?
    }

    public func uniqueRecord(_ unique: StarGift.UniqueGift, showNumber: Bool, key: String) -> Value {
        record(.initialize(unique, showNumber: showNumber), key: key)
    }

    public func record(_ option: GiftCardAsset, key: String, surface: PlatformColor? = nil) -> Value {
        let frame = context.flatMap { EmojiFrames.register(file: option.file, context: $0) }
        cards[key] = (frame, option.peer)
        var fields = CardFields(asset: key, model: frame?.themedKey ?? "", key: key, id: "gift." + key, giftId: option.gift.map { String($0.id) } ?? key,
                                decimal: walletDecimalSeparator, grouping: walletGroupingSeparator, liquid: Platform.current.glass.enabled,
                                animated: option.file?.isAnimatedSticker == true, payment: option.payment != nil, market: option.nativeStarUniqueGift != nil,
                                bare: option.nativeStarUniqueGift != nil && !option.showNumber, profile: option.nativeProfileGift != nil,
                                preview: option.preview, transfer: option.transferable, grid: option.profileGrid,
                                scale: Double(System.backingScale), now: Int(Date().timeIntervalSince1970))
        fields.surface = surface.flatMap { LoomColorHex.clampedSRGB($0.cgColor) }
        fields.toggle = option.selected
        if let generic = option.gift?.generic {
            fields.title = generic.title
            fields.emoji = [generic.file.customEmojiText, generic.file.stickerText].compactMap { $0 }.first { !$0.isEmpty }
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
            if let backdrop = CollectibleContent(gift: unique) {
                fields.backdropKey = backdrops.backdrop(backdrop)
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
        if let palette, palette.theme === theme { return palette.value }
        let colors = theme.colors
        let value: Value = .record([
            "dark": .bool(colors.isDark),
            "accent": .string(LoomColorHex.clampedSRGB(colors.accent)),
            "background": .string(LoomColorHex.clampedSRGB(colors.background)),
            "text": .string(LoomColorHex.clampedSRGB(colors.text)),
            "filter": giftColorFilter(),
        ])
        palette = (theme, value)
        return value
    }

    public var images: LoomImageSource { backdrops }
}

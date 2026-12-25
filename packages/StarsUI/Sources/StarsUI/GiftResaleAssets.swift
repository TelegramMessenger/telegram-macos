import ChatModeTypes
import FeatureNavigation
import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils
import InputDataUI
import CurrencyFormat
import LoomCore
import LoomTelegram
import LoomUI; import PlatformServices

public final class GiftResaleAssets: LoomBoundLibrary, LoomResaleAssets {
    public typealias OwnedGift = ProfileGiftsContext.State.StarGift
    private let context: any AccountContextProtocol
    public let peerId: PeerId
    public let gift: StarGift.Gift?
    public var checkout: GiftCheckout?
    public let craftGiftsContext: CraftGiftsContext?
    public let excludedReferences: Set<StarGiftReference>
    public let craftPickerMode: String
    private let validateGift: ((OwnedGift) -> Bool)?
    private let selectGift: ((OwnedGift) -> Void)?
    private let cards: GiftCardsLoom
    private let images: MarketplaceAttributeImages
    public var owned: [String: OwnedGift] = [:]
    public var unlisted: [String: StarGift.UniqueGift] = [:]
    public var listings: [String: StarGift.UniqueGift] = [:]
    public var attributes: [String: StarGift.UniqueGift.Attribute] = [:]
    public var collectionIds: Set<Int64> = [], selectedCollections: [Int64] = []
    public var resale: ResaleGiftsContext?
    private var collectionFiles: [String: TelegramMediaFile] = [:]
    private let purchases = DisposableSet()
    private var purchased: OwnedGift?
    private var accepted: (id: String, gift: OwnedGift)?

    deinit { purchases.dispose() }

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        (self.context, peerId) = (context, arguments.peer("peerId") ?? context.peerId)
        gift = arguments.native("gift")
        craftGiftsContext = arguments.native("craftContext")
        excludedReferences = arguments.native("excluded") ?? []
        craftPickerMode = arguments.state["craftPickerMode"]?.asString ?? ""
        validateGift = arguments.native("validate")
        selectGift = arguments.native("select")
        cards = GiftCardsLoom(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
        images = MarketplaceAttributeImages(context: context)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state.merge(["craft": .bool(craftGiftsContext != nil), "backingScale": .double(Double(System.backingScale))]) { $1 }
        (screen.layers, screen.images) = (cards.layers, images.source(fallback: cards.images))
    }

    public func finish(_ result: Value) {
        guard let accepted, accepted.id == result.asString else { return }
        self.accepted = nil
        selectGift?(accepted.gift)
    }

    public var appearance: Signal<Void, NoError> { appearanceSignal |> map { _ in () } }
    public var format: LoomRecord {
        ["glass": .bool(Platform.current.glass.enabled), "blurEnabled": .bool(Platform.current.glass.blurEnabled), "groupingSeparator": .string(walletGroupingSeparator),
         "decimalSeparator": .string(walletDecimalSeparator), "timeOffset": .int(Int(context.timestamp) - Int(Date().timeIntervalSince1970))]
    }
    public var rules: (String, String, Bool, Bool) {
        let config = context.appConfiguration
        return (config.getStringValue("stargifts_stars_resale", orElse: "default"), config.getStringValue("stargifts_ton_resale", orElse: "default"),
                config.getBoolValue("stargifts_fragment_resale_enabled", orElse: false), config.isWalletAvailable)
    }
    public func artwork(_ files: [String: TelegramMediaFile]) {
        collectionFiles = files
        cards.keep(Set(owned.keys).union(listings.keys).union(unlisted.keys))
    }
    public func image(_ file: TelegramMediaFile, _ id: String) -> String { images.register(file, id: id) }
    public func card(_ unique: StarGift.UniqueGift, _ key: String, _ listed: Bool) -> Value? {
        guard unique.file != nil else { return nil }
        if listed {
            guard StarsHooks.shared.allowsGiftResaleListing(unique), unique.isListedOnchain ? unique.resell(.ton) != nil : unique.resellStars(context) != nil else { return nil }
        }
        return cards.record(key: key, input: unique) { cards.uniqueRecord(unique, showNumber: true, key: key) }
    }
    public func trait(_ attribute: StarGift.UniqueGift.Attribute) -> (String, Value) { (attribute.name, attribute.rarity.craftValue) }

    public func balance(_ currency: String, _ call: LoomCall) {
        let window = call.window(in: context)
        if currency == "stars" { context.showStars(in: window) }
        if currency == "ton" { AppActions.perform(.starsOpenMarketplaceWallet, context, window) }
    }
    public func menu(_ event: String, _ menu: Value, _ call: LoomCall) {
        guard let view = call.origin as? LoomView, let provider = context as? LoomUIContextProviding else { return }
        let images = MarketplaceAttributeImages(context: context)
        let items = LoomMenuItem.parse(menu).map { item -> LoomMenuItem in
            if !item.separator, let file = self.collectionFiles[item.reply.text] {
                return LoomMenuItem(title: item.title, reply: item.reply, checked: item.checked, image: images.register(file, id: item.reply.text))
            }
            guard !item.separator, let attribute = self.attributes[item.reply.text] else { return item }
            if let colors = MarketplaceAttributeImages.backdropColors(attribute) {
                var row = item
                row.display["drawable"] = .record(["gradient": .list(colors.map { .string(LoomColorHex.clampedSRGB($0)) }), "width": .int(18), "height": .int(18)])
                return row
            }
            return LoomMenuItem(title: item.title, reply: item.reply, checked: item.checked, image: images.register(attribute, id: item.reply.text))
        }
        var options = LoomMenuOptions()
        options.images = images.source()
        view.withMenu(options) {
            _ = view.showMenu(items, context: provider.loomUI.context, media: provider.loomMedia, hasIcon: { _ in false }, pick: { call.send(event, [$0.reply]) })
        }
    }
    public func picker(_ event: String, _ request: LoomRecord, _ call: LoomCall) {
        guard let provider = context as? LoomUIContextProviding else { return }
        let kind = request["kind"]?.asString ?? ""
        let images = MarketplaceAttributeImages(context: context)
        var artwork: [String: Value] = [:], backdrops: [String: Value] = [:]
        for item in request["items"]?.asList ?? [] {
            guard case let .record(record) = item, let id = record["id"]?.asString else { continue }
            if let file = collectionFiles[id] {
                artwork[id] = .string(images.register(file, id: id))
            } else if let attribute = attributes[id] {
                if let colors = MarketplaceAttributeImages.backdropColors(attribute) {
                    backdrops[id] = .list(colors.map { .string(LoomColorHex.clampedSRGB($0)) })
                } else {
                    artwork[id] = .string(images.register(attribute, id: id))
                }
            }
        }
        var state = request.dictionary
        state["artwork"] = .record(LoomRecord(artwork))
        state["backdrops"] = .record(LoomRecord(backdrops))
        guard let picker = LoomScreens.modal("stars.marketplace.picker", context: context, state: state, native: ["images": images.source(fallback: provider.loomImages)], onResult: { result in
            call.send(event, [.string(kind), result])
        }) else { return }
        LoomScreens.present(picker, for: call.window(in: context))
    }
    private func purchaseHandler(_ event: String, _ call: LoomCall) -> (OwnedGift) -> Void {
        { [weak self] gift in
            guard let self else { return }
            purchased = gift
            call.send(event, [.string("purchased")])
        }
    }
    public func openListing(_ event: String, _ id: String, _ call: LoomCall) {
        guard craftPickerMode.isEmpty, let listedGift = self.listings[id] ?? unlisted[id], let resale = self.resale else { return }
        let tileID = "gift." + id
        let view = call.origin as? LoomView
        guard let preview = LoomScreens.modal("stars.gift.nft", context: context, state: ["toPeerId": .string(String(peerId.toInt64()))], native: ["gift": StarGift.unique(listedGift), "source": StarGiftNftSource.quickLook(nil, listedGift), "purpose": Star_TransactionPurpose.starGift(gift: .unique(listedGift), convertStars: nil, text: nil, entities: nil, nameHidden: false, savedToProfile: false, converted: false, fromProfile: false, upgraded: true, prepaidUpgradeHash: nil, transferStars: nil, canExportDate: nil, reference: nil, sender: nil, saverId: nil, canTransferDate: nil, canResaleDate: nil, dropOriginalDetailsStars: nil, canUpgrade: false, number: nil, isRefunded: false, canCraftAt: nil, craftChancePermille: nil, upgradeStars: nil), "resaleContext": resale, "onPurchase": purchaseHandler(event, call)]) else { return }
        LoomScreens.present(preview, for: call.window(in: context), source: view.map { .element(tileID, in: $0) } ?? .automatic)
    }
    public func buy(_ event: String, _ id: String, _ call: LoomCall) {
        guard craftPickerMode.isEmpty, let listedGift = self.listings[id], let resale = self.resale else { return }
        if let craftGiftsContext, peerId == context.peerId, !StarsHooks.shared.restrictGiftResaleToStars, listedGift.isListedOnchain, listedGift.flags.contains(.isFixedSale) {
            let purchased = purchaseHandler(event, call)
            AppActions.perform(.starsBuyCraftGift, context, (call.window(in: context), listedGift, { gift in
                resale.reload()
                craftGiftsContext.reload()
                purchased(.placeholder(gift: gift, reference: .slug(slug: gift.slug)))
            }))
            return
        }
        guard listedGift.resell != nil, !listedGift.usesOnchainSale, StarsHooks.shared.allowsGiftResaleListing(listedGift) else {
            openListing(event, id, call)
            return
        }
        let view = call.origin as? LoomView
        guard let checkout else { return }
        GiftResalePurchase.start(checkout, context: context, gift: listedGift, toPeerId: peerId, window: call.window(in: context), morphSource: { [weak view] in
            view?.interactionView(id: "craftBuy")
        }, giftsContext: nil, resaleContext: resale, disposables: self.purchases, call: call, onPurchase: purchaseHandler(event, call), onFinish: {})
    }
    public func accept(_ event: String, _ id: String, _ call: LoomCall) {
        let candidate: OwnedGift?
        if craftPickerMode == "demo", let listed = self.listings[id], !excludedReferences.contains(.slug(slug: listed.slug)) {
            candidate = .placeholder(gift: listed, reference: nil)
        } else if id == "purchased" {
            candidate = self.purchased
            self.purchased = nil
        } else {
            candidate = selectGift == nil ? nil : self.owned[id]
        }
        accepted = candidate.flatMap { validateGift?($0) == false ? nil : (id, $0) }
        call.send(event, [.bool(accepted != nil), .string(id)])
    }
}

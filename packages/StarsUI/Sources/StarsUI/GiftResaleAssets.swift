import QuartzCore
import Colors
import LoomAppKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import CurrencyFormat
import LoomCore
import LoomTelegram
import LoomUI

public final class GiftResaleAssets {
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

    init(context: any AccountContextProtocol, peerId: PeerId, gift: StarGift.Gift?, craftGiftsContext: CraftGiftsContext?, excludedReferences: Set<StarGiftReference>, craftPickerMode: String, validateGift: ((OwnedGift) -> Bool)?, selectGift: ((OwnedGift) -> Void)?) {
        (self.context, self.peerId, self.gift, self.craftGiftsContext) = (context, peerId, gift, craftGiftsContext)
        (self.excludedReferences, self.craftPickerMode, self.validateGift, self.selectGift) = (excludedReferences, craftPickerMode, validateGift, selectGift)
        cards = GiftCardsLoom(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
        images = MarketplaceAttributeImages(context: context)
    }

    func configuration(marketLink: [String: String]) -> LoomScreenConfiguration {
        let craft = craftGiftsContext != nil
        return LoomScreenConfiguration(state: ["marketLink": marketLink.loomValue, "craft": .bool(craft), "craftPickerMode": .string(craftPickerMode), "backingScale": .double(Double(System.backingScale))],
            layers: cards.layers, images: images.source(fallback: cards.images),
            meta: craft ? ["analytics": "gifts.craft.picker", "header": true, "closeButton": true, "width": 420] : [:],
            onResult: { [self] result in
                guard let accepted, accepted.id == result.asString else { return }
                self.accepted = nil
                selectGift?(accepted.gift)
            }, configure: { [self] controller in
                _ = (controller as? LoomScreenModal)?.screen.hostObject("giftResale") { self }
            })
    }

    public var appearance: Signal<Void, NoError> { appearanceSignal |> map { _ in () } }
    public var format: LoomRecord {
        ["glass": .bool(System.liquidGlass), "blurEnabled": .bool(System.blurEnabled), "groupingSeparator": .string(walletGroupingSeparator),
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
        if currency == "stars" { showStarsTopup(context: context, source: .account, for: window) }
        if currency == "ton" { AppActions.perform(.starsOpenMarketplaceWallet, context, window) }
    }
    public func menu(_ event: String, _ menu: Value, _ call: LoomCall) {
        guard let view = call.origin as? LoomView, let provider = context as? LoomUIContextProviding else { return }
        let images = MarketplaceAttributeImages(context: context)
        var swatches: [String: [CGColor]] = [:]
        let items = LoomMenuItem.parse(menu).map { item -> LoomMenuItem in
            if !item.separator, let file = self.collectionFiles[item.reply.text] {
                return LoomMenuItem(title: item.title, reply: item.reply, checked: item.checked, image: images.register(file, id: item.reply.text))
            }
            guard !item.separator, let attribute = self.attributes[item.reply.text] else { return item }
            if let colors = MarketplaceAttributeImages.backdropColors(attribute) {
                let source = "marketplaceSwatch:" + item.reply.text
                swatches[source] = colors.map(\.cgColor)
                var row = item
                row.display["drawable"] = .record(["source": .string(source), "width": .int(18), "height": .int(18)])
                return row
            }
            return LoomMenuItem(title: item.title, reply: item.reply, checked: item.checked, image: images.register(attribute, id: item.reply.text))
        }
        var options = LoomMenuOptions()
        options.images = images.source()
        options.layers = { [swatches] element in
            let name = element.style.image
            let source = name.hasSuffix(":hot") ? String(name.dropLast(4)) : name
            guard let colors = swatches[source] else { return nil }
            return MarketplaceBackdropSwatch(colors: colors)
        }
        view.withMenu(options) {
            _ = view.showMenu(items, context: provider.loomUI.context, media: provider.loomMedia, hasIcon: { _ in false }, pick: { call.send(event, [$0.reply]) })
        }
    }
    public func picker(_ event: String, _ request: LoomRecord, _ call: LoomCall) {
        guard let provider = context as? LoomUIContextProviding else { return }
        let kind = request["kind"]?.asString ?? ""
        let images = MarketplaceAttributeImages(context: context)
        let pickerArtwork = images.source(fallback: provider.loomImages)
        let items = (request["items"]?.asList ?? []).map { item -> Value in
            guard case let .record(record) = item, let id = record["id"]?.asString else { return item }
            var fields = record.dictionary
            if let file = self.collectionFiles[id] {
                fields["image"] = .string(images.register(file, id: id))
            } else if let attribute = self.attributes[id] {
                if let colors = MarketplaceAttributeImages.backdropColors(attribute) {
                    fields["backdrop"] = .list(colors.map { .string(LoomColorHex.clampedSRGB($0.srgba)) })
                } else {
                    fields["image"] = .string(images.register(attribute, id: id))
                }
            }
            return .record(LoomRecord(fields))
        }
        var state = request.dictionary
        state["items"] = .list(items)
        guard let picker = LoomScreens.make(.bundled(id: "stars.marketplace.picker", bundle: .module), environment: provider.loomUI, account: context, state: state, images: pickerArtwork, onResult: { result in
            call.send(event, [.string(kind), result])
        }) as? LoomScreenModal else { return }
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
        LoomScreens.present(preview, for: (view?.window as? Window) ?? context.window, source: view.map { .element(tileID, in: $0) } ?? .automatic)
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

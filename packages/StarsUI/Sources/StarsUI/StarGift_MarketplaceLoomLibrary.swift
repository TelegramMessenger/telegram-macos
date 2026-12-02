import Cocoa
import TGUIKit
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
import LocalAnimations
import Localization

struct MarketplaceListings: Equatable {
    let sorting: ResaleGiftsContext.Sorting
    let filterAttributes: [ResaleGiftsContext.Attribute]
    let currencyFilter: ResaleGiftsContext.CurrencyFilter
    let gifts: [StarGift]
    let attributes: [StarGift.UniqueGift.Attribute]
    let attributeCount: [ResaleGiftsContext.Attribute: Int32]
    let count: Int32?
    let dataState: ResaleGiftsContext.State.DataState
}

extension MarketplaceListings {
    init(_ state: ResaleGiftsContext.State) {
        self.init(sorting: state.sorting, filterAttributes: state.filterAttributes, currencyFilter: state.currencyFilter, gifts: state.gifts, attributes: state.attributes, attributeCount: state.attributeCount, count: state.count, dataState: state.dataState)
    }
}

enum StarGift_MarketplaceLoomLibrary {
    typealias OwnedGift = ProfileGiftsContext.State.StarGift

    struct Capabilities {
        let state: [String: Value]
        let libraries: LoomLibraries
        let layers: LoomHostedLayerFactory
        let images: LoomImageSource
        let hostTextRegistry: LoomHostText
        let meta: [String: Value]
        let onResult: ((Value) -> Void)?
    }

    private struct Currency {
        let id: String
        let titleKey: String
        let filter: ResaleGiftsContext.CurrencyFilter

        static let stars = Currency(id: "stars", titleKey: "StarGift.MarketplaceController.ForStars", filter: .stars)
        static let ton = Currency(id: "ton", titleKey: "StarGift.MarketplaceController.ForGrams", filter: .ton)
        static let fragment = Currency(id: "fragment", titleKey: "StarGift.MarketplaceController.FromFragment", filter: .fragment)
    }

    private final class Store {
        var owned: [String: OwnedGift] = [:]
        var listings: [String: StarGift.UniqueGift] = [:]
        var attributes: [String: StarGift.UniqueGift.Attribute] = [:]
        var listingRecords: [String: (gift: StarGift.UniqueGift, value: Value)] = [:]
        var appearance: Appearance?
        var purchased: OwnedGift?
        var accepted: (id: String, gift: OwnedGift)?
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, gift: StarGift.Gift, craftGiftsContext: CraftGiftsContext?, excludedReferences: Set<StarGiftReference> = [], validateGift: ((OwnedGift) -> Bool)? = nil, selectGift: ((OwnedGift) -> Void)? = nil) -> Capabilities {
        let craft = craftGiftsContext != nil
        let forAnotherPeer = peerId != context.peerId
        let restrictToStars = StarsHooks.shared.restrictGiftResaleToStars
        let (currencies, initialCurrency) = currencyConfiguration(context: context, craft: craft, forAnotherPeer: forAnotherPeer, restrictToStars: restrictToStars)
        let resale = ResaleGiftsContext(account: context.account, giftId: gift.id, forCrafting: craft, currencyFilter: initialCurrency, onchainFixedSalesOnly: forAnotherPeer, ownListingsExcluded: forAnotherPeer)
        let stars = context.starsContext
        let grams: Signal<Int64?, NoError>
        if currencies.contains(where: { $0.filter == .ton || $0.filter == .fragment }), let balance = AppActions.perform(.starsMarketplaceGramBalance, context, ()) ?? nil {
            grams = .single(nil) |> then(balance |> map(Optional.some))
        } else {
            grams = .single(nil)
        }
        let owned: Signal<[OwnedGift], NoError>
        if let craftGiftsContext {
            owned = .single([]) |> then(craftGiftsContext.state |> map { state in
                state.gifts.filter { gift in
                    gift.gift.unique?.file != nil && (gift.reference.map(excludedReferences.contains) != true)
                }
            })
        } else {
            owned = .single([])
        }
        let store = Store()
        let cards = GiftCardsLoom(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let libraries = makeLibraries()
        libraries.implementSource("marketplace.state") { _, _, update in
            stars.load(force: true)
            let balances = .single(Int64(0)) |> then(stars.state |> map { $0?.balance.value ?? 0 })
            let listings = .single(nil) |> then(resale.state |> map { Optional(MarketplaceListings($0)) })
            let disposable = (combineLatest(listings, owned, balances, grams, appearanceSignal) |> deliverOnMainQueue).start(next: { listings, owned, stars, grams, _ in
                update(record(context: context, gift: gift, listings: listings, owned: owned, stars: stars, grams: grams, currencies: currencies, initialCurrency: initialCurrency, showCurrencyFilters: !craft && !restrictToStars, store: store, cards: cards))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("marketplace.loadMore") { _, _ in resale.loadMore() }
        libraries.implementAction("marketplace.openBalance") { args, call in
            let window = ((call.origin as? LoomView)?.window as? Window) ?? context.window
            switch args.first?.asString {
            case "stars":
                if let controller = Star_ListScreen(context: context, source: .account) {
                    showModal(with: controller, for: window)
                }
            case "ton":
                AppActions.perform(.starsOpenMarketplaceWallet, context, window)
            default:
                break
            }
        }
        libraries.implementAction("marketplace.balanceMenu") { args, call in
            guard args.count == 3, let view = call.origin as? LoomView else { return }
            let event = args[0].text
            let starsTitle = L.accountSettings.stars
            let gramsTitle = "My Grams"
            let starIcon = TelegramThemeHooks.shared.image(.iconMenuStarOutline).precomposed(theme.colors.text)
            let starsItem = ContextMenuItem(starsTitle, handler: { call.send(event, [.string("stars")]) },
                                            image: NSImage(cgImage: starIcon, size: starIcon.backingSize), removeTail: false)
            let gramsItem = ContextMenuItem(gramsTitle, handler: { call.send(event, [.string("ton")]) },
                                            itemImage: MenuAnimation.menu_gram.value, removeTail: false)
            starsItem.attributedTitle = balanceMenuTitle(starsTitle, amount: args[1].text)
            gramsItem.attributedTitle = balanceMenuTitle(gramsTitle, amount: args[2].text)
            view.showMenu([starsItem, gramsItem])
        }
        libraries.implementAction("marketplace.setSorting") { args, _ in
            switch args.first?.asString {
            case "date": resale.updateSorting(.date)
            case "value": resale.updateSorting(.value)
            case "number": resale.updateSorting(.number)
            default: break
            }
        }
        libraries.implementAction("marketplace.setAttributes") { args, _ in
            guard let ids = args.first?.asList else { return }
            let existing = resale.currentState?.filterAttributes ?? []
            let attributes = ids.compactMap { id in
                store.attributes[id.text].flatMap(filterAttribute) ?? existing.first { attributeID($0) == id.text }
            }
            resale.updateFilterAttributes(attributes)
        }
        libraries.implementAction("marketplace.setCurrencies") { args, _ in
            guard let ids = args.first?.asList else { return }
            let filter = ResaleGiftsContext.CurrencyFilter(currencies.filter { ids.contains(.string($0.id)) }.map(\.filter))
            guard !filter.isEmpty else { return }
            resale.updateCurrencyFilter(filter)
        }
        libraries.implementAction("marketplace.attributeMenu") { args, call in
            guard args.count == 2, let view = call.origin as? LoomView, let provider = context as? LoomUIContextProviding else { return }
            let event = args[0].text
            let images = MarketplaceAttributeImages(context: context)
            let items = LoomMenuItem.parse(args[1]).map { item -> LoomMenuItem in
                guard !item.separator, let attribute = store.attributes[item.reply.text] else { return item }
                return LoomMenuItem(title: item.title, reply: item.reply, checked: item.checked, image: images.register(attribute, id: item.reply.text))
            }
            var options = LoomMenuOptions()
            options.images = images
            view.withMenu(options) {
                _ = view.showMenu(items, context: provider.loomUI.context, media: provider.loomMedia, hasIcon: { _ in false }, pick: { call.send(event, [$0.reply]) })
            }
        }
        libraries.implementAction("marketplace.openListing") { args, call in
            guard args.count == 2, let listedGift = store.listings[args[1].text] else { return }
            let event = args[0].text
            let tileID = "gift." + args[1].text
            let view = call.origin as? LoomView
            guard let preview = StarGift_Nft_Controller(context: context, gift: .unique(listedGift), source: .quickLook(nil, listedGift), purpose: .starGift(gift: .unique(listedGift), convertStars: nil, text: nil, entities: nil, nameHidden: false, savedToProfile: false, converted: false, fromProfile: false, upgraded: true, prepaidUpgradeHash: nil, transferStars: nil, canExportDate: nil, reference: nil, sender: nil, saverId: nil, canTransferDate: nil, canResaleDate: nil, dropOriginalDetailsStars: nil, canUpgrade: false, number: nil, isRefunded: false, canCraftAt: nil, craftChancePermille: nil, upgradeStars: nil), resaleContext: resale, toPeerId: peerId, onPurchase: { [weak store] purchased in
                guard let store else { return }
                store.purchased = purchased
                call.send(event, [.string("purchased")])
            }) else { return }
            showModal(with: preview, for: (view?.window as? Window) ?? context.window, morphSource: { [weak view] in
                view?.interactionView(id: tileID)
            })
        }
        libraries.implementAction("marketplace.pickGift") { args, call in
            guard args.count == 2 else { return }
            let id = args[1].text
            let candidate: OwnedGift?
            if id == "purchased" {
                candidate = store.purchased
                store.purchased = nil
            } else {
                candidate = selectGift == nil ? nil : store.owned[id]
            }
            if let candidate, validateGift?(candidate) != false {
                store.accepted = (id, candidate)
                call.send(args[0].text, [.bool(true), .string(id)])
            } else {
                call.send(args[0].text, [.bool(false), .string(id)])
            }
        }
        libraries.implementAction("marketplace.reloadOwnedGifts") { _, _ in craftGiftsContext?.reload() }
        return capabilities(craft: craft, libraries: libraries, cards: cards, onResult: { result in
            guard let accepted = store.accepted, accepted.id == result.asString else { return }
            store.accepted = nil
            selectGift?(accepted.gift)
        })
    }

    private static func makeLibraries() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.marketplace])
        libraries.implement("marketplace.textWidth") { args in
            guard args.count >= 3, let size = args[1].asDouble, (1...100).contains(size) else { return .int(0) }
            let font: NSFont = args[2].text == "medium" ? .medium(CGFloat(size)) : .normal(CGFloat(size))
            let limit = args.count == 4 ? args[3].asDouble.map { CGFloat(max(0, $0)) } : nil
            let label = args[0].text
            let text = NSAttributedString(string: limit == 0 && !label.isEmpty ? "…" : label, attributes: [.font: font])
            let availableWidth = limit == 0 ? .greatestFiniteMagnitude : min(limit ?? .greatestFiniteMagnitude, .greatestFiniteMagnitude)
            let width = TextSystem.shapeAttributedText(text, maxWidth: availableWidth, alignment: .natural, lineLimit: 1)?.size.width ?? 0
            return .double(Double(width))
        }
        libraries.implement("marketplace.remainingTime") { args in
            guard let seconds = args.first?.asInt, seconds >= 0 else { return .string("") }
            return .string(autoremoveLocalized(seconds))
        }
        return libraries
    }

    private static func balanceMenuTitle(_ title: String, amount: String) -> NSAttributedString {
        let text = NSMutableAttributedString()
        text.append(string: title + "\n", color: theme.colors.text, font: .normal(.text))
        text.append(string: amount, color: theme.colors.grayText, font: .normal(.small))
        return text
    }

    private static func currencyConfiguration(context: any AccountContextProtocol, craft: Bool, forAnotherPeer: Bool, restrictToStars: Bool) -> ([Currency], ResaleGiftsContext.CurrencyFilter) {
        if restrictToStars { return ([], .stars) }
        if craft { return ([], []) }
        let configuration = context.appConfiguration
        var currencies: [Currency] = []
        var initial: ResaleGiftsContext.CurrencyFilter = []
        for (currency, key) in [(Currency.stars, "stargifts_stars_resale"), (.ton, "stargifts_ton_resale")] {
            let mode = configuration.getStringValue(key, orElse: "default")
            if mode != "hidden" {
                currencies.append(currency)
                if mode != "visible" {
                    initial.insert(currency.filter)
                }
            }
        }
        if !forAnotherPeer && configuration.getBoolValue("stargifts_fragment_resale_enabled", orElse: false) {
            currencies.append(.fragment)
            initial.insert(.fragment)
        }
        if initial.isEmpty {
            initial = ResaleGiftsContext.CurrencyFilter(currencies.map(\.filter))
        }
        return (currencies, initial)
    }

    private static func filterAttribute(_ attribute: StarGift.UniqueGift.Attribute) -> ResaleGiftsContext.Attribute? {
        switch attribute {
        case let .model(_, file, _, _): return .model(file.fileId.id)
        case let .backdrop(_, id, _, _, _, _, _): return .backdrop(id)
        case let .pattern(_, file, _): return .pattern(file.fileId.id)
        default: return nil
        }
    }

    private static func attributeID(_ attribute: ResaleGiftsContext.Attribute) -> String {
        switch attribute {
        case let .model(id): return "model:\(id)"
        case let .backdrop(id): return "backdrop:\(id)"
        case let .pattern(id): return "symbol:\(id)"
        }
    }

    private static func currencyIDs(_ filter: ResaleGiftsContext.CurrencyFilter, currencies: [Currency]) -> Value {
        .list(currencies.filter { filter.contains($0.filter) }.map { .string($0.id) })
    }

    private static func record(context: any AccountContextProtocol, gift: StarGift.Gift, listings: MarketplaceListings?, owned: [OwnedGift], stars: Int64, grams: Int64?, currencies: [Currency], initialCurrency: ResaleGiftsContext.CurrencyFilter, showCurrencyFilters: Bool, store: Store, cards: GiftCardsLoom) -> Value {
        store.owned.removeAll(keepingCapacity: true)
        store.listings.removeAll(keepingCapacity: true)
        store.attributes.removeAll(keepingCapacity: true)
        if store.appearance != appAppearance {
            store.appearance = appAppearance
            store.listingRecords.removeAll()
            cards.reset()
        }
        let ownedRows = owned.compactMap { owned -> Value? in
            guard let unique = owned.gift.unique, let file = unique.file else { return nil }
            let id = "owned." + unique.slug
            guard store.owned[id] == nil else { return nil }
            store.owned[id] = owned
            return cards.craftingRecord(unique, file: file, key: id, unlockAt: owned.canCraftAt)
        }.chunks(3).map(Value.list)

        let resaleRows = (listings?.gifts ?? []).compactMap { gift -> Value? in
            guard let unique = gift.unique, unique.file != nil, StarsHooks.shared.allowsGiftResaleListing(unique) else { return nil }
            guard unique.isListedOnchain ? unique.resell(.ton) != nil : unique.resellStars(context) != nil else { return nil }
            guard store.listings[unique.slug] == nil else { return nil }
            store.listings[unique.slug] = unique
            if let cached = store.listingRecords[unique.slug], cached.gift == unique { return cached.value }
            let value = cards.record(.initialize(unique, context: context, showNumber: true), key: unique.slug)
            store.listingRecords[unique.slug] = (unique, value)
            return value
        }.chunks(3).map(Value.list)
        if store.listingRecords.count > store.listings.count {
            store.listingRecords = store.listingRecords.filter { store.listings[$0.key] != nil }
        }
        cards.keep(Set(store.owned.keys).union(store.listings.keys))

        let attributes = (listings?.attributes ?? []).compactMap { attribute -> Value? in
            guard let filter = filterAttribute(attribute) else { return nil }
            let id = attributeID(filter)
            guard store.attributes[id] == nil else { return nil }
            store.attributes[id] = attribute
            return .record(["id": .string(id), "name": .string(attribute.name), "count": .int(Int(listings?.attributeCount[filter] ?? 0))])
        }
        let sorting: String
        switch listings?.sorting {
        case .value: sorting = "value"
        case .number: sorting = "number"
        case .date: sorting = "date"
        case nil: sorting = ""
        }
        let loading: Bool
        let canLoadMore: Bool
        switch listings?.dataState {
        case let .ready(more, _):
            loading = false
            canLoadMore = more
        case .loading, nil:
            loading = true
            canLoadMore = false
        }
        let count: Int = Int(listings?.count.map(Int64.init) ?? gift.availability?.resale ?? 0)
        let selected: [Value] = (listings?.filterAttributes ?? []).map { attribute -> Value in .string(attributeID(attribute)) }
        let currencyRecords: [Value] = currencies.map { currency -> Value in .record(["id": .string(currency.id), "title": .string(currency.titleKey)]) }
        let selectedCurrencies: Value = currencyIDs(listings?.currencyFilter ?? initialCurrency, currencies: currencies)
        let initialCurrencies: Value = currencyIDs(initialCurrency, currencies: currencies)
        let starsText: String = walletFormattedNumber(stars, walletGroupingSeparator)
        let balanceLabel: String = L.star.purchaseBalance("").trimmingCharacters(in: .whitespacesAndNewlines)
        let gramsValue: Value = grams.map { amount -> Value in .string(formatTonAmountText(amount)) } ?? .null
        let timeOffset: Int = Int(context.timestamp) - Int(Date().timeIntervalSince1970)
        return .record([
            "ready": true,
            "title": .string(gift.title ?? "-"),
            "count": .int(count),
            "hasListingState": .bool(listings != nil),
            "loading": .bool(loading),
            "canLoadMore": .bool(canLoadMore),
            "sorting": .string(sorting),
            "attributes": .list(attributes),
            "selected": .list(selected),
            "currencies": .list(currencyRecords),
            "selectedCurrencies": selectedCurrencies,
            "initialCurrencies": initialCurrencies,
            "showSortSelection": .bool(!showCurrencyFilters),
            "glass": .bool(System.liquidGlass),
            "blurEnabled": .bool(System.blurEnabled),
            "craftChipColor": .string(GiftCardsLoom.hex(theme.colors.darkGrayText)),
            "textInk": .string(GiftCardsLoom.hex(theme.colors.text)),
            "stars": .string(starsText),
            "balanceLabel": .string(balanceLabel),
            "grams": gramsValue,
            "timeOffset": .int(timeOffset),
            "owned": .list(ownedRows),
            "listings": .list(resaleRows),
        ])
    }

    private static func capabilities(craft: Bool, libraries: LoomLibraries, cards: GiftCardsLoom, onResult: ((Value) -> Void)? = nil) -> Capabilities {
        let cardImages = cards.images
        let cardLayers = cards.layers
        let arrow = TelegramThemeHooks.shared.image(.iconAffiliateExpand).size
        return Capabilities(
            state: [
                "craft": .bool(craft),
                "backingScale": .double(Double(System.backingScale)),
                "chipArrowWidth": .double(Double(arrow.width)),
                "chipArrowHeight": .double(Double(arrow.height)),
            ],
            libraries: libraries,
            layers: cardLayers,
            images: MarketplaceImages(fallback: cardImages),
            hostTextRegistry: cards.hostTextRegistry,
            meta: craft ? ["analytics": "gifts.craft.picker", "header": true, "closeButton": true] : [:],
            onResult: onResult
        )
    }

#if DEBUG
    static func lab(context: any AccountContextProtocol, gift: StarGift.Gift, listings: MarketplaceListings, owned: [OwnedGift], craft: Bool, grams: Int64?) -> Capabilities {
        let libraries = makeLibraries()
        let cards = GiftCardsLoom(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let currencies: [Currency] = craft ? [] : [.stars, .ton, .fragment]
        libraries.implementSource("marketplace.state") { _, _, update in
            update(record(context: context, gift: gift, listings: listings, owned: owned, stars: 1_250, grams: grams, currencies: currencies, initialCurrency: listings.currencyFilter, showCurrencyFilters: !craft, store: Store(), cards: cards))
            return {}
        }
        return capabilities(craft: craft, libraries: libraries, cards: cards)
    }
#endif
}

private final class MarketplaceImages: LoomImageSource {
    private let fallback: LoomImageSource

    init(fallback: LoomImageSource) {
        self.fallback = fallback
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("marketplaceIcon:") || fallback.handles(name)
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix("marketplaceIcon:") && fallback.appliesTransforms(name)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        return fallback.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        loadImage(name, size: size, scale: scale, options: LoomImageOptions(), update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix("marketplaceIcon:") else {
            return fallback.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        let image: NSImage
        let parts = name.split(separator: ":")
        switch parts.dropFirst().first {
        case "balanceStar":
            update(TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed(), true)
            return nil
        case "balanceGram":
            update(TelegramThemeHooks.shared.image(.iconTonBalanceFilled).precomposed(), true)
            return nil
        case "date": image = TelegramThemeHooks.shared.image(.menuCalendarUp)
        case "value": image = TelegramThemeHooks.shared.image(.menuCashUp)
        case "number": image = TelegramThemeHooks.shared.image(.menuHashtagUp)
        default: image = TelegramThemeHooks.shared.image(.iconAffiliateExpand)
        }
        let ink = parts.count > 2 ? UInt32(parts[2].dropFirst(), radix: 16) : nil
        let color = ink.map { NSColor(srgbRed: CGFloat($0 >> 24) / 255, green: CGFloat(($0 >> 16) & 0xff) / 255, blue: CGFloat(($0 >> 8) & 0xff) / 255, alpha: CGFloat($0 & 0xff) / 255) } ?? theme.colors.text
        update(image.precomposed(color), false)
        return nil
    }
}

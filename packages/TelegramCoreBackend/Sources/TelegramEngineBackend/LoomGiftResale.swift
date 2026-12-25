import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

public typealias LoomGiftCheckout = (
    peer: (PeerId) -> Signal<EnginePeer?, NoError>,
    form: (BotPaymentInvoiceSource) -> Signal<BotPaymentForm, BotPaymentFormRequestError>,
    balance: (Bool) -> Signal<StarsAmount, NoError>,
    pay: (Int64, BotPaymentInvoiceSource) -> Signal<SendBotPaymentResult, SendBotPaymentFormError>,
    purchased: (StarGift.UniqueGift, ProfileGiftsContext?, ResaleGiftsContext?) -> Void
)

public protocol LoomResaleAssets: AnyObject {
    var checkout: LoomGiftCheckout? { get set }
    var peerId: PeerId { get }
    var gift: StarGift.Gift? { get }
    var craftGiftsContext: CraftGiftsContext? { get }
    var craftPickerMode: String { get }
    var excludedReferences: Set<StarGiftReference> { get }
    var resale: ResaleGiftsContext? { get set }
    var owned: [String: ProfileGiftsContext.State.StarGift] { get set }
    var unlisted: [String: StarGift.UniqueGift] { get set }
    var listings: [String: StarGift.UniqueGift] { get set }
    var attributes: [String: StarGift.UniqueGift.Attribute] { get set }
    var appearance: Signal<Void, NoError> { get }
    var format: LoomRecord { get }
    var rules: (String, String, Bool, Bool) { get }
    var collectionIds: Set<Int64> { get set }
    var selectedCollections: [Int64] { get set }
    func artwork(_ files: [String: TelegramMediaFile])
    func image(_ file: TelegramMediaFile, _ id: String) -> String
    func card(_ unique: StarGift.UniqueGift, _ key: String, _ listed: Bool) -> Value?
    func trait(_ attribute: StarGift.UniqueGift.Attribute) -> (String, Value)
    func balance(_ currency: String, _ call: LoomCall)
    func menu(_ event: String, _ menu: Value, _ call: LoomCall)
    func picker(_ event: String, _ request: LoomRecord, _ call: LoomCall)
    func openListing(_ event: String, _ id: String, _ call: LoomCall)
    func buy(_ event: String, _ id: String, _ call: LoomCall)
    func accept(_ event: String, _ id: String, _ call: LoomCall)
}

extension LoomAppDataAccountBackend {
    private typealias OwnedGift = ProfileGiftsContext.State.StarGift
    private typealias Currency = ResaleGiftsContext.CurrencyFilter

    func resaleAssets(_ call: LoomCall) -> (any LoomResaleAssets)? {
        hooks.hostObject("giftResale", call) as? any LoomResaleAssets
    }

    private func currencies(_ assets: any LoomResaleAssets) -> ([(String, Currency)], Currency) {
        if hooks.restrictGiftResaleToStars() { return ([], .stars) }
        let (stars, ton, fragment, _) = assets.rules
        if assets.gift == nil { return ton == "hidden" ? ([], .stars) : ([("stars", .stars), ("ton", .ton)], []) }
        if assets.craftGiftsContext != nil { return ([], []) }
        var allowed: [(String, Currency)] = [], initial: Currency = []
        for (id, filter, mode) in [("stars", Currency.stars, stars), ("ton", .ton, ton), ("fragment", .fragment, fragment && assets.peerId == engine.account.peerId ? "default" : "hidden")] where mode != "hidden" {
            allowed.append((id, filter))
            if mode != "visible" { initial.insert(filter) }
        }
        return (allowed, initial.isEmpty ? Currency(allowed.map { $0.1 }) : initial)
    }

    private func resaleFunds() -> Signal<Int64?, NoError> {
        let revenue = engine.payments.peerStarsRevenueContext(peerId: engine.account.peerId, ton: true)
        return combineLatest(hooks.walletBalance(), revenue.state) |> map { wallet, state -> Int64? in
            withExtendedLifetime(revenue) {}
            let balance = state.stats?.balances.availableBalance
            let earnings = balance?.currency == .ton ? max(0, balance?.amount.value ?? 0) : 0
            let (total, overflow) = max(0, wallet ?? 0).addingReportingOverflow(earnings)
            return overflow ? Int64.max : total
        } |> distinctUntilChanged
    }

    var giftCheckout: LoomGiftCheckout? {
        ({ [engine] in engine.data.get(EngineItem.Peer.Peer(id: $0)) },
         { [engine] in engine.payments.fetchBotPaymentForm(source: $0, themeParams: nil) },
         { [hooks] ton in (ton ? hooks.ton : LoomAppDataAccountHooks.balance(hooks.context?.starsContext)) |> take(1) |> map { $0?.balance ?? .init(value: 0, nanos: 0) } },
         { [engine] in engine.payments.sendStarsPaymentForm(formId: $0, source: $1) },
         { [hooks] gift, profile, resale in
             _ = (LoomAppDataAccountHooks.balance(hooks.context?.starsContext, force: true) |> take(1)).startStandalone()
             hooks.context?.tonContext.load(force: true)
             hooks.context?.starsSubscriptionsContext.load(force: true)
             profile?.removeStarGift(gift: .unique(gift))
             resale?.removeStarGift(gift: .unique(gift))
         })
    }

    func observeResale(_ assets: any LoomResaleAssets, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        assets.checkout = giftCheckout
        let craftGiftsContext = assets.craftGiftsContext, excludedReferences = assets.excludedReferences
        let (allowed, initial) = currencies(assets)
        let other = assets.peerId != engine.account.peerId
        let resale: ResaleGiftsContext
        if let gift = assets.gift {
            resale = ResaleGiftsContext(account: engine.account, source: .collection(giftId: gift.id), forCrafting: craftGiftsContext != nil, currencyFilter: initial, onchainFixedSalesOnly: other, ownListingsExcluded: other)
        } else {
            resale = ResaleGiftsContext(account: engine.account, source: .market, forCrafting: false, initialSorting: .date, currencyFilter: initial)
        }
        assets.resale = resale
        let funds: Signal<Int64?, NoError> = allowed.contains { $0.1 != .stars } && assets.rules.3 ? .single(nil) |> then(resaleFunds()) : .single(nil)
        let owned: Signal<([OwnedGift], Bool), NoError>
        if let craftGiftsContext {
            owned = .single(([], true)) |> then(craftGiftsContext.state |> map { state in
                let loading: Bool
                switch state.dataState {
                case .loading:
                    loading = true
                case let .ready(more, _):
                    loading = more
                    if more { craftGiftsContext.loadMore() }
                }
                let gifts = state.gifts.filter { gift in
                    if case let .unique(unique) = gift.gift, gift.reference.map(excludedReferences.contains) != true {
                        return !excludedReferences.contains(.slug(slug: unique.slug))
                    }
                    return false
                }
                return (gifts, loading)
            })
        } else {
            owned = .single(([], false))
        }
        let listings: Signal<ResaleGiftsContext.State?, NoError> = assets.craftPickerMode == "owned" ? .single(nil) : (.single(nil) |> then(resale.state |> map(Optional.some)))
        let catalog: Signal<[StarGift.Gift], NoError> = assets.gift != nil ? .single([]) : engine.payments.cachedStarGifts() |> map { all in
            (all ?? []).compactMap { item -> StarGift.Gift? in
                if case let .generic(gift) = item, (gift.availability?.resale ?? 0) > 0 { return gift }
                return nil
            }
        } |> distinctUntilChanged
        let jobs = DisposableSet()
        if assets.gift == nil { jobs.add(engine.payments.keepStarGiftsUpdated().startStrict()) }
        jobs.add((combineLatest(listings, owned, funds, catalog, assets.appearance) |> deliverOnMainQueue).start(next: { [weak self] state, inventory, balance, collections, _ in
            guard let self else { return }
            emit(LoomAppDataUpdate(self.resaleRecord(assets, state, inventory, balance, collections, allowed, initial)))
        }))
        return jobs.dispose
    }

    func resaleAction(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let assets = resaleAssets(call), let resale = assets.resale else { return }
        switch requestAction.fields {
        case .resaleNext: resale.loadMore()
        case .resaleSort(let id, let descending):
            switch id {
            case "date": resale.updateSorting(.date)
            case "number": resale.updateSorting(.number)
            default: resale.updateSorting(assets.gift == nil && descending == true ? .valueDescending : .value)
            }
        case .resaleQuery(let id): if assets.gift == nil { resale.updateQuery(id) }
        case .resaleCollections(let items):
            let ids = items.map(\.text)
            guard assets.gift == nil else { return }
            let selected = ids.compactMap { $0.hasPrefix("collection:") ? Int64($0.dropFirst(11)) : nil }
            guard selected.allSatisfy({ assets.collectionIds.contains($0) }) else { return }
            assets.selectedCollections = selected
            resale.updateGiftIds(selected)
        case .resaleAttributes(let items):
            let ids = items.map(\.text)
            let existing = resale.currentState?.filterAttributes ?? []
            resale.updateFilterAttributes(ids.compactMap { id in
                assets.attributes[id].flatMap(Self.filterAttribute) ?? existing.first { Self.attributeID($0) == id }
            })
        case .resaleCurrencies(let items):
            let ids = items.map(\.text)
            let filter = Currency(currencies(assets).0.filter { ids.contains($0.0) }.map { $0.1 })
            if !filter.isEmpty { resale.updateCurrencyFilter(assets.gift == nil && filter.contains(.ton) ? [] : filter) }
        case .reloadCraftInventory: assets.craftGiftsContext?.reload()
        case .giftBalance(let id): assets.balance(id, call)
        case .giftAttributeMenu(let id, let inputItems): assets.menu(id, Value.list(inputItems), call)
        case .giftFilter(let id, let inputRequest): assets.picker(id, inputRequest, call)
        case .giftListing(let id, let inputId): assets.openListing(id, inputId, call)
        case .buyGiftListing(let id, let inputId): assets.buy(id, inputId, call)
        case .acceptGift(let id, let inputId): assets.accept(id, inputId, call)
        default: break
        }
    }

    func unlisted(_ offerable: Bool, _ offset: String, _ call: LoomCall) {
        guard let assets = resaleAssets(call), assets.craftGiftsContext == nil, let state = assets.resale?.currentState else { return call.reply(.null) }
        if offerable && offset.isEmpty { assets.unlisted.removeAll() }
        let ids = assets.gift.map { [$0.id] } ?? state.giftIds
        let page = engine.payments.getUnlistedStarGifts(giftIds: ids, attributes: state.filterAttributes, offerable: offerable, offset: offset, limit: 30)
        _ = (page |> deliverOnMainQueue).startStandalone(next: { [weak assets] page in
            guard let assets, let page else { return call.reply(.null) }
            let rows = page.gifts.compactMap { gift -> Value? in
                assets.unlisted[gift.slug] = gift
                return assets.card(gift, gift.slug, false)
            }
            call.reply(.record(["cards": .list(rows), "next": .optionalString(page.nextOffset)]))
        })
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

    private func resaleRecord(_ assets: any LoomResaleAssets, _ listings: ResaleGiftsContext.State?, _ inventory: ([OwnedGift], Bool), _ balance: Int64?, _ catalog: [StarGift.Gift], _ allowed: [(String, Currency)], _ initial: Currency) -> Value {
        let gift = assets.gift
        assets.owned = [:]
        assets.listings = [:]
        assets.attributes = [:]
        assets.collectionIds = Set(catalog.map { $0.id })
        var ownedAttributes: [String: StarGift.UniqueGift.Attribute] = [:]
        let ownedCards = inventory.0.compactMap { owned -> Value? in
            guard case let .unique(unique) = owned.gift else { return nil }
            let id = "owned." + unique.slug
            guard assets.owned[id] == nil, let card = assets.card(unique, id, false) else { return nil }
            assets.owned[id] = owned
            let traits = unique.attributes.compactMap { attribute -> Value? in
                guard let filter = Self.filterAttribute(attribute) else { return nil }
                let key = Self.attributeID(filter)
                ownedAttributes[key] = attribute
                return .string(key)
            }
            return ["id": .string(id), "card": card, "traits": .list(traits), "date": .integer(owned.date), "number": .integer(unique.number),
                    "unlockAt": .optionalInt(owned.canCraftAt), "chancePermille": .optionalInt(unique.craftChancePermille)]
        }
        let items = (listings?.gifts ?? []).compactMap { item -> Value? in
            guard case let .unique(unique) = item, assets.listings[unique.slug] == nil,
                  assets.craftPickerMode != "demo" || !assets.excludedReferences.contains(.slug(slug: unique.slug)),
                  let card = assets.card(unique, unique.slug, true) else { return nil }
            assets.listings[unique.slug] = unique
            return card
        }
        var files: [String: TelegramMediaFile] = [:]
        let collections: [Value] = catalog.map { item in
            let key = "collection:" + String(item.id)
            files[key] = item.file
            return ["id": .string(key), "image": .string(assets.image(item.file, key)), "name": .string(item.title ?? "-"),
                    "count": .integer(item.availability?.resale ?? 0), "floorStars": .optionalInt(item.availability?.minResaleStars)]
        }
        assets.artwork(files)
        let attributes = (listings?.attributes ?? []).compactMap { attribute -> Value? in
            guard let filter = Self.filterAttribute(attribute) else { return nil }
            let id = Self.attributeID(filter)
            guard assets.attributes[id] == nil else { return nil }
            assets.attributes[id] = attribute
            let (name, rarity) = assets.trait(attribute)
            let crafted: Bool
            if case let .model(_, _, _, flag) = attribute { crafted = flag } else { crafted = false }
            return ["id": .string(id), "name": .string(name), "crafted": .bool(crafted), "count": .integer(listings?.attributeCount[filter] ?? 0), "rarity": rarity]
        }
        let ownedOptions: [Value] = ownedAttributes.map { id, attribute in
            assets.attributes[id] = attribute
            let (name, rarity) = assets.trait(attribute)
            return ["id": .string(id), "name": .string(name), "rarity": rarity]
        }
        let sorting: String
        switch listings?.sorting {
        case .value, .valueDescending: sorting = "value"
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
        func ids(_ selected: Currency) -> Value { .list(allowed.compactMap { selected.contains($0.1) ? .string($0.0) : nil }) }
        return .record(assets.format.merging([
            "ready": true, "market": .bool(gift == nil), "title": .optionalString(gift?.title), "query": .string(listings?.query ?? ""),
            "sortDescending": .bool(listings?.sorting == .valueDescending), "collections": .list(collections),
            "selectedCollections": .list(assets.selectedCollections.map { .string("collection:" + String($0)) }),
            "unlistedCount": .optionalInt(listings?.unlistedCount), "listingCount": .optionalInt(listings?.count), "collectionListingCount": .optionalInt(gift?.availability?.resale),
            "hasListingState": .bool(listings != nil), "loading": .bool(loading), "canLoadMore": .bool(canLoadMore), "sorting": .string(sorting),
            "attributes": .list(attributes), "selected": .list((listings?.filterAttributes ?? []).map { .string(Self.attributeID($0)) }),
            "currencies": .list(allowed.map { ["id": .string($0.0)] }), "selectedCurrencies": ids(listings?.currencyFilter ?? initial),
            "initialCurrencies": ids(initial), "showSortSelection": .bool(assets.craftGiftsContext != nil || hooks.restrictGiftResaleToStars()),
            "grams": .optionalInt(balance), "owned": .list(ownedCards), "ownedLoading": .bool(inventory.1),
            "ownedAttributes": .list(ownedOptions), "listings": .list(items)
        ]))
    }
}

import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramTheme

extension GiftResaleAssets {
    private typealias Currency = ResaleGiftsContext.CurrencyFilter

    private func currencies() -> ([(String, Currency)], Currency) {
        if StarGift.UniqueGift.resaleOnlyForStars { return ([], .stars) }
        let config = context.appConfiguration
        let stars = config.getStringValue("stargifts_stars_resale", orElse: "default"), ton = config.getStringValue("stargifts_ton_resale", orElse: "default")
        let fragment = config.getBoolValue("stargifts_fragment_resale_enabled", orElse: false) && peerId == context.peerId
        if gift == nil { return ton == "hidden" ? ([], .stars) : ([("stars", .stars), ("ton", .ton)], []) }
        if craftGiftsContext != nil { return ([], []) }
        var allowed: [(String, Currency)] = [], initial: Currency = []
        for (id, filter, mode) in [("stars", Currency.stars, stars), ("ton", .ton, ton), ("fragment", .fragment, fragment ? "default" : "hidden")] where mode != "hidden" {
            allowed.append((id, filter))
            if mode != "visible" { initial.insert(filter) }
        }
        return (allowed, initial.isEmpty ? Currency(allowed.map { $0.1 }) : initial)
    }

    private func resaleFunds(_ wallet: Signal<Int64?, NoError>) -> Signal<Int64?, NoError> {
        let revenue = context.engine.payments.peerStarsRevenueContext(peerId: context.peerId, ton: true)
        return combineLatest(wallet, revenue.state) |> map { wallet, state -> Int64? in
            withExtendedLifetime(revenue) {}
            let balance = state.stats?.balances.availableBalance
            let earnings = balance?.currency == .ton ? max(0, balance?.amount.value ?? 0) : 0
            let (total, overflow) = max(0, wallet ?? 0).addingReportingOverflow(earnings)
            return overflow ? Int64.max : total
        } |> distinctUntilChanged
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .resale else { return nil }
        let craftGiftsContext = craftGiftsContext, excludedReferences = excludedReferences, engine = context.engine
        let (allowed, initial) = currencies()
        let other = peerId != context.peerId
        let resale: ResaleGiftsContext
        if let gift {
            resale = ResaleGiftsContext(account: engine.account, source: .collection(giftId: gift.id), forCrafting: craftGiftsContext != nil, currencyFilter: initial, onchainFixedSalesOnly: other, ownListingsExcluded: other)
        } else {
            resale = ResaleGiftsContext(account: engine.account, source: .market, forCrafting: false, initialSorting: .date, currencyFilter: initial)
        }
        self.resale = resale
        let funds: Signal<Int64?, NoError> = allowed.contains { $0.1 != .stars } && context.appConfiguration.isWalletAvailable ? .single(nil) |> then(resaleFunds(backend.walletBalance)) : .single(nil)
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
        let listings: Signal<ResaleGiftsContext.State?, NoError> = craftPickerMode == "owned" ? .single(nil) : (.single(nil) |> then(resale.state |> map(Optional.some)))
        let catalog: Signal<[StarGift.Gift], NoError> = gift != nil ? .single([]) : engine.payments.cachedStarGifts() |> map { all in
            (all ?? []).compactMap { item -> StarGift.Gift? in
                if case let .generic(gift) = item, (gift.availability?.resale ?? 0) > 0 { return gift }
                return nil
            }
        } |> distinctUntilChanged
        let jobs = DisposableSet()
        if gift == nil { jobs.add(engine.payments.keepStarGiftsUpdated().startStrict()) }
        jobs.add((combineLatest(listings, owned, funds, catalog, appearanceSignal) |> deliverOnMainQueue).start(next: { [weak self] state, inventory, balance, collections, _ in
            guard let self else { return }
            emit(LoomAppDataUpdate(resaleRecord(state, inventory, balance, collections, allowed, initial)))
        }))
        return jobs.dispose
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard let resale else { return false }
        switch action.fields {
        case .resaleNext: resale.loadMore()
        case .resaleSort(let id, let descending):
            switch id {
            case "date": resale.updateSorting(.date)
            case "number": resale.updateSorting(.number)
            default: resale.updateSorting(gift == nil && descending == true ? .valueDescending : .value)
            }
        case .resaleQuery(let id): if gift == nil { resale.updateQuery(id) }
        case .resaleCollections(let items):
            let selected = items.compactMap { $0.text.hasPrefix("collection:") ? Int64($0.text.dropFirst(11)) : nil }
            guard gift == nil, collectionIds.isSuperset(of: selected) else { break }
            selectedCollections = selected
            resale.updateGiftIds(selected)
        case .resaleAttributes(let items):
            let existing = resale.currentState?.filterAttributes ?? []
            resale.updateFilterAttributes(items.map(\.text).compactMap { id in
                attributes[id].flatMap(Self.filterAttribute) ?? existing.first { Self.attributeID($0) == id }
            })
        case .resaleCurrencies(let items):
            let ids = items.map(\.text)
            let filter = Currency(currencies().0.filter { ids.contains($0.0) }.map { $0.1 })
            if !filter.isEmpty { resale.updateCurrencyFilter(gift == nil && filter.contains(.ton) ? [] : filter) }
        case .reloadCraftInventory: craftGiftsContext?.reload()
        case .giftBalance(let currency): balance(currency, call)
        case .giftAttributeMenu(let event, let items): menu(event, .list(items), call)
        case .giftFilter(let event, let request): picker(event, request, call)
        case .giftListing(let event, let id): openListing(event, id, call)
        case .buyGiftListing(let event, let id): buy(event, id, call)
        case .acceptGift(let event, let id): accept(event, id, call)
        default: return false
        }
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .resaleUnlisted(offerable, offset) = write.fields else { return false }
        guard craftGiftsContext == nil, let state = resale?.currentState else {
            call.reply()
            return true
        }
        if offerable && offset.isEmpty { unlisted.removeAll() }
        let page = context.engine.payments.getUnlistedStarGifts(giftIds: gift.map { [$0.id] } ?? state.giftIds, attributes: state.filterAttributes, offerable: offerable, offset: offset, limit: 30)
        _ = (page |> deliverOnMainQueue).startStandalone(next: { [weak self] page in
            guard let self, let page else { return call.reply(.null) }
            let rows = page.gifts.compactMap { gift -> Value? in
                self.unlisted[gift.slug] = gift
                return self.card(gift, gift.slug, false)
            }
            call.reply(["cards": .list(rows), "next": .optionalString(page.nextOffset)])
        })
        return true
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

    private func resaleRecord(_ state: ResaleGiftsContext.State?, _ inventory: ([OwnedGift], Bool), _ balance: Int64?, _ catalog: [StarGift.Gift], _ allowed: [(String, Currency)], _ initial: Currency) -> Value {
        owned = [:]
        listings = [:]
        attributes = [:]
        collectionIds = Set(catalog.map { $0.id })
        var ownedAttributes: [String: StarGift.UniqueGift.Attribute] = [:]
        let ownedCards = inventory.0.compactMap { item -> Value? in
            guard case let .unique(unique) = item.gift else { return nil }
            let id = "owned." + unique.slug
            guard owned[id] == nil, let card = card(unique, id, false) else { return nil }
            owned[id] = item
            let traits = unique.attributes.compactMap { attribute -> Value? in
                guard let filter = Self.filterAttribute(attribute) else { return nil }
                let key = Self.attributeID(filter)
                ownedAttributes[key] = attribute
                return .string(key)
            }
            return ["id": .string(id), "card": card, "traits": .list(traits), "date": .integer(item.date), "number": .integer(unique.number),
                    "unlockAt": .optionalInt(item.canCraftAt), "chancePermille": .optionalInt(unique.craftChancePermille)]
        }
        let items = (state?.gifts ?? []).compactMap { item -> Value? in
            guard case let .unique(unique) = item, listings[unique.slug] == nil,
                  craftPickerMode != "demo" || !excludedReferences.contains(.slug(slug: unique.slug)),
                  let card = card(unique, unique.slug, true) else { return nil }
            listings[unique.slug] = unique
            return card
        }
        var files: [String: TelegramMediaFile] = [:]
        let collections: [Value] = catalog.map { item in
            let key = "collection:" + String(item.id)
            files[key] = item.file
            return ["id": .string(key), "image": .string(image(item.file, key)), "name": .string(item.title ?? "-"),
                    "count": .integer(item.availability?.resale ?? 0), "floorStars": .optionalInt(item.availability?.minResaleStars)]
        }
        artwork(files)
        let options = (state?.attributes ?? []).compactMap { attribute -> Value? in
            guard let filter = Self.filterAttribute(attribute) else { return nil }
            let id = Self.attributeID(filter)
            guard attributes[id] == nil else { return nil }
            attributes[id] = attribute
            let crafted: Bool
            if case let .model(_, _, _, flag) = attribute { crafted = flag } else { crafted = false }
            return ["id": .string(id), "name": .string(attribute.name), "crafted": .bool(crafted), "count": .integer(state?.attributeCount[filter] ?? 0), "rarity": LoomAppDataAccountBackend.rarity(attribute.rarity)]
        }
        let ownedOptions: [Value] = ownedAttributes.map { id, attribute in
            attributes[id] = attribute
            return ["id": .string(id), "name": .string(attribute.name), "rarity": LoomAppDataAccountBackend.rarity(attribute.rarity)]
        }
        let sorting: String
        switch state?.sorting {
        case .value, .valueDescending: sorting = "value"
        case .number: sorting = "number"
        case .date: sorting = "date"
        case nil: sorting = ""
        }
        let loading: Bool
        let canLoadMore: Bool
        switch state?.dataState {
        case .ready(true, nil), .loading, nil:
            loading = true
            canLoadMore = false
        case let .ready(more, _):
            loading = false
            canLoadMore = more
        }
        func ids(_ selected: Currency) -> Value { .list(allowed.compactMap { selected.contains($0.1) ? .string($0.0) : nil }) }
        return .record(format.merging([
            "ready": true, "market": .bool(gift == nil), "title": .optionalString(gift?.title), "query": .string(state?.query ?? ""),
            "sortDescending": .bool(state?.sorting == .valueDescending), "collections": .list(collections),
            "selectedCollections": .list(selectedCollections.map { .string("collection:" + String($0)) }),
            "unlistedCount": .optionalInt(state?.unlistedCount), "listingCount": .optionalInt(state?.count), "collectionListingCount": .optionalInt(gift?.availability?.resale),
            "hasListingState": .bool(state != nil), "loading": .bool(loading), "canLoadMore": .bool(canLoadMore), "sorting": .string(sorting),
            "attributes": .list(options), "selected": .list((state?.filterAttributes ?? []).map { .string(Self.attributeID($0)) }),
            "currencies": .list(allowed.map { ["id": .string($0.0)] }), "selectedCurrencies": ids(state?.currencyFilter ?? initial),
            "initialCurrencies": ids(initial), "showSortSelection": .bool(craftGiftsContext != nil || StarGift.UniqueGift.resaleOnlyForStars),
            "grams": .optionalInt(balance), "owned": .list(ownedCards), "ownedLoading": .bool(inventory.1),
            "ownedAttributes": .list(ownedOptions), "listings": .list(items)
        ]))
    }
}

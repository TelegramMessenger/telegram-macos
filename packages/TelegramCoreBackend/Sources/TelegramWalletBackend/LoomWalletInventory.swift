import Foundation
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import WalletContext

@available(macOS 10.15, *)
public protocol LoomWalletFeed: AnyObject {
    var walletContext: WalletContext { get }
    func configure(_ config: WalletConfiguration)
    func receive(_ state: WalletContext.State)
}

@available(macOS 10.15, *)
public protocol LoomCollectibleSlot: AnyObject {
    var walletContext: WalletContext { get }
    var disposables: DisposableSet { get }
    var loadMoreDisposable: MetaDisposable { get }
    var isActive: Bool { get }
    var colorCollectionGifts: [String: StarGift.Gift] { get set }
    var visualAssets: Signal<LoomRecord, NoError> { get }
    var selected: WalletContext.Collectible? { get }
    var selection: ((Int?) -> Void)? { get set }
    func configure(_ config: WalletConfiguration)
    func display(_ item: WalletContext.Collectible, gift: StarGift.UniqueGift?, listed: Bool, own: StarGift.UniqueGift?, reload: Bool)
    func transfer(call: LoomCall, event: String)
    func usernameTargets(_ name: String, _ call: LoomCall)
    func assignUsername(_ name: String, _ target: String, _ call: LoomCall)
    func craftCollectible(_ address: String, _ call: LoomCall)
    func openTopUp(walletAddress: String)
    func openOwnListing()
    func openTrait(_ key: String)
    func openValue(call: LoomCall, event: String)
    func performCardAction(color: Bool, delay: Double, call: LoomCall, event: String)
    func openColorCollection(_ key: String)
}

@available(macOS 10.15, *)
extension LoomAppDataAccountBackend {
    func collectibleSlot(_ call: LoomCall) -> (any LoomCollectibleSlot)? {
        hooks.hostObject("collectible", call) as? any LoomCollectibleSlot
    }

    private static func inventoryItem(_ item: WalletContext.Collectible, gift: StarGift.UniqueGift?, listing: StarGift.UniqueGift?,
                                      own: Bool, visible: Bool?, wallet: WalletContext.State, index: Int, count: Int, explorer: String) -> LoomRecord {
        func address(_ value: String) -> Value { .string(WalletContext.transferAddress(from: value) ?? value) }
        let kind: String
        switch item.kind {
        case .gift: kind = "gift"
        case .anonymousNumber: kind = "anonymousNumber"
        case .username: kind = "username"
        case .other: kind = "other"
        }
        var traits: LoomRecord = [:], owner: Value = .null
        if case let .address(value) = listing?.owner { owner = address(value) }
        for attribute in gift?.attributes ?? [] {
            guard case let .record(trait) = variant(attribute), let name = trait["name"], let key = trait["kind"]?.text else { continue }
            traits[key == "pattern" ? "symbol" : key] = ["name": name, "rarity": trait["rarity"] ?? .null]
        }
        let page = wallet.collectibles
        return ["ready": true, "kind": .string(kind), "hasListing": .bool(listing != nil), "ownListing": .bool(own),
                "isMySale": .bool(listing?.isMySale == true), "address": .string(item.address), "displayAddress": address(item.address),
                "nftOwner": item.nft.map { address($0.ownerAddress) } ?? .null, "listingOwner": owner,
                "walletOwner": wallet.walletAddress.map(address) ?? .null, "walletAddress": .string(wallet.walletAddress ?? ""),
                "phase": .string(walletPhase(wallet.phase)), "balance": .optionalInt(wallet.balance.currentValue), "name": .string(item.name),
                "resellAmounts": .list((listing?.resellAmounts ?? []).map { ["ton": .bool($0.currency == .ton), "amount": .integer($0.amount.value)] }),
                "collectionName": .optionalString(item.collectionName), "collectionUrl": .string(item.collectionUrl ?? ""),
                "description": .optionalString(item.description), "giftSlug": .optionalString(item.giftSlug), "explorerBase": .string(explorer),
                "displayedOnProfile": visible.map(Value.bool) ?? .null, "lottieId": .optionalString(item.lottie?.resource.id.stringRepresentation),
                "attributes": .list(item.attributes.map { ["key": .string($0.key), "value": .string($0.value)] }),
                "giftTraits": .record(traits), "hasNftGift": .bool(item.nft?.gift != nil),
                "availability": gift.map { ["issued": .integer($0.availability.issued), "total": .integer($0.availability.total)] } ?? .null,
                "valueAmount": .optionalInt(gift?.valueAmount), "valueCurrency": .optionalString(gift?.valueCurrency),
                "index": .int(index), "count": .int(count), "nextPage": page.nextPage.map { .string("\($0.generation):\($0.offset)") } ?? .null,
                "refreshing": .bool(page.isRefreshing), "loadingMore": .bool(page.isLoadingMore),
                "pageError": .bool(page.error != nil), "walletBusy": .bool(wallet.activeOperation != nil)]
    }

    func watchCollectible(_ slot: any LoomCollectibleSlot, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        guard var item = slot.selected else { return {} }
        let jobs = DisposableSet(), lookup = MetaDisposable(), engine = self.engine
        jobs.add(lookup)
        var state = slot.walletContext.stateValue, items = state.collectibles.items, index = 0
        var gift: StarGift.UniqueGift?, remote: StarGift.UniqueGift?, visible: [String: Bool] = [:]
        var explorer = WalletConfiguration.defaultValue.explorerUrl
        let records = ValuePromise<LoomRecord>(ignoreRepeated: true)
        func publish(_ host: any LoomCollectibleSlot, reload: Bool) {
            var listing = remote ?? item.nft?.gift
            if listing?.isMySale != true && listing?.isListedOnchain != true { listing = nil }
            var own = listing?.isMySale == true
            if let listing, !listing.canChangeOnchainSalePrice, case let .address(owner) = listing.owner {
                own = own || WalletContext.isSelfTransfer(recipient: owner, walletAddress: state.walletAddress)
            }
            if let gift { visible[gift.slug] = gift.hostPeerId == engine.account.peerId }
            host.display(item, gift: gift, listed: listing != nil, own: own ? listing : nil, reload: reload)
            records.set(Self.inventoryItem(item, gift: gift, listing: listing, own: own, visible: item.giftSlug.flatMap { visible[$0] },
                                           wallet: state, index: index, count: items.count, explorer: explorer))
        }
        func refresh(_ host: any LoomCollectibleSlot) {
            lookup.set(nil)
            gift = item.nft?.gift
            publish(host, reload: true)
            guard item.kind == .gift, let slug = item.giftSlug else { return }
            let cached = engine.payments.cachedUniqueStarGift(slug: slug) |> map { ($0, false) }
            let server = engine.payments.getUniqueStarGift(slug: slug) |> map { (Optional($0), true) }
            |> `catch` { _ -> Signal<(StarGift.UniqueGift?, Bool), NoError> in .complete() }
            lookup.set((cached |> then(server) |> deliverOnMainQueue).start(next: { [weak host, selected = item, wallet = state.walletAddress] result, fresh in
                guard let host, let result, result.slug == slug, item.giftSlug == slug, item.address == selected.address,
                      item.nft?.gift == selected.nft?.gift, item.nft?.ownerAddress == selected.nft?.ownerAddress, state.walletAddress == wallet else { return }
                if fresh, result.isMySale || (result.isListedOnchain && selected.nft?.gift?.isMySale != true) { remote = result }
                gift = result
                publish(host, reload: false)
            }))
        }
        slot.selection = { [weak slot] target in
            guard let slot else { return }
            if let target {
                guard items.indices.contains(target) else { return }
                index = target
                item = items[index]
                remote = nil
            }
            refresh(slot)
        }
        var initialized = false
        jobs.add((slot.walletContext.state |> deliverOnMainQueue).start(next: { [weak slot] next in
            guard let slot else { return }
            items = next.collectibles.items
            if let found = items.firstIndex(where: { $0.address == item.address }) { index = found }
            else { index = min(index, items.count); items.insert(item, at: index) }
            let updated = items[index]
            let reload = !initialized || updated.nft?.gift != item.nft?.gift || updated.nft?.ownerAddress != item.nft?.ownerAddress
                || next.walletAddress != state.walletAddress || updated.giftSlug != item.giftSlug
            initialized = true
            item = updated
            state = next
            if reload { remote = nil; refresh(slot) } else { publish(slot, reload: false) }
        }))
        jobs.add((engine.data.subscribe(EngineItem.Configuration.App()) |> deliverOnMainQueue).start(next: { [weak slot] app in
            guard let slot else { return }
            let config = WalletConfiguration.with(appConfiguration: app)
            explorer = config.explorerUrl
            slot.configure(config)
            if initialized { publish(slot, reload: false) }
        }))
        jobs.add(combineLatest(queue: .mainQueue(), slot.visualAssets, records.get()).start(next: { media, record in
            emit(LoomAppDataUpdate(.record(record.merging(media.dictionary))))
        }))
        return { [weak slot] in slot?.selection = nil; jobs.dispose() }
    }

    func collectibleAction(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let slot = collectibleSlot(call), slot.isActive else { return }
        switch requestAction.fields {
        case .selectCollectible(let inputIndex): slot.selection?(inputIndex)
        case .collectiblesNext(let key, let inputPage):
            slot.loadMoreDisposable.set((slot.walletContext.loadMoreCollectibles() |> deliverOnMainQueue).start(error: { _ in
                call.send(key, [Value.string(inputPage)])
            }))
        case .transferCollectible(let key): slot.transfer(call: call, event: key)
        case .ownListing: slot.openOwnListing()
        case .giftTrait(let key): slot.openTrait(key)
        case .giftValue(let key): slot.openValue(call: call, event: key)
        case .placeCollectible(let inputColor, let inputEvent, let inputDelay): slot.performCardAction(color: inputColor, delay: inputDelay, call: call, event: inputEvent)
        case .cardCollection(let key): slot.openColorCollection(key)
        case .displayOnProfile(let key, let inputShown, let inputEvent):
            guard key == slot.selected?.giftSlug else { return call.send(inputEvent, [false]) }
            let update = engine.payments.displayStarGift(peerId: inputShown ? engine.account.peerId : nil, slug: key)
            slot.disposables.add((update |> deliverOnMainQueue).start(error: { _ in call.send(inputEvent, [false]) }, completed: { [weak slot] in
                call.send(inputEvent, [true])
                if slot?.selected?.giftSlug == key { slot?.selection?(nil) }
            }))
        default: break
        }
    }

    func cardCollections(_ slot: any LoomCollectibleSlot, _ call: LoomCall) {
        let config = engine.data.get(EngineItem.Configuration.App())
        let gifts = engine.payments.cachedStarGifts() |> take(1)
        slot.disposables.add((combineLatest(config, gifts) |> deliverOnMainQueue).start(next: { [weak slot] app, catalog in
            guard let slot, slot.isActive else { return call.reply(.list([])) }
            let allowed = WalletConfiguration.with(appConfiguration: app).cardBackgroundGiftCollections ?? []
            var available: [String: StarGift.Gift] = [:]
            for case let .generic(gift) in catalog ?? [] {
                let key = (gift.title ?? "").filter { $0.isLetter || $0.isNumber }
                if allowed.contains(key), available[key] == nil { available[key] = gift }
            }
            slot.colorCollectionGifts = available
            call.reply(.list(allowed.compactMap { key in
                guard let gift = available[key] else { return nil }
                return ["key": .string(key), "title": .string(gift.title ?? key)]
            }))
        }))
    }
}

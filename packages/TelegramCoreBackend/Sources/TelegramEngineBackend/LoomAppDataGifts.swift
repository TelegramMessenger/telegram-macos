import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    func messageFee(_ id: PeerId) -> AppDataSignal {
        engine.data.subscribe(EngineItem.Peer.SendPaidMessageStars(id: id))
        |> map { fee in LoomAppDataUpdate(fee.map { .record(["value": .integer($0.value), "nanos": .integer($0.nanos)]) } ?? .null) }
        |> distinctUntilChanged(isEqual: { $0.value == $1.value })
    }
    func starsRevenue(_ id: PeerId) -> AppDataSignal {
        let revenue = engine.payments.peerStarsRevenueContext(peerId: id, ton: false)
        return revenue.state |> map { state in
            withExtendedLifetime(revenue) {}
            guard let balances = state.stats?.balances else { return .emptyUpdate }
            return LoomAppDataUpdate(.record(["available": .integer(balances.availableBalance.amount.value),
                "current": .integer(balances.currentBalance.amount.value), "overall": .integer(balances.overallRevenue.amount.value),
                "withdrawEnabled": .bool(balances.withdrawEnabled), "nextWithdrawalAt": .optionalInt(balances.nextWithdrawalTimestamp)]))
        } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
    }
    func sendGiftOffer(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        guard case .sendGiftOffer(let inputPeerId, let inputSlug, let inputCurrency, let inputAmount, let inputDuration, let inputFee) = requestWrite.fields else { return }
        guard let id = Int64(inputPeerId).map(PeerId.init), let duration = Int32(exactly: inputDuration) else {
            return call.fail("invalid")
        }
        let currency: CurrencyAmount.Currency = inputCurrency == "TON" ? .ton : .stars
        if hooks.restrictGiftResaleToStars(), currency == .ton { return call.fail("failed") }
        let offer = CurrencyAmount(amount: StarsAmount(value: Int64(inputAmount), nanos: 0), currency: currency)
        call.waiveTimeout()
        _ = (engine.payments.sendStarGiftOffer(peerId: id, slug: inputSlug, amount: offer, duration: duration, allowPaidStars: inputFee.map(Int64.init))
        |> deliverOnMainQueue).startStandalone(next: { _ in call.reply(.null) }, error: { _ in call.fail("failed") }, completed: { call.reply(.null) })
    }
    func crafting(_ source: LoomAppDataAccountHooks.CraftSource, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let owned: Signal<CraftGiftsContext.State?, NoError> = .single(nil) |> then(source.craft.state |> map(Optional.some))
        let models: Signal<[StarGift.UniqueGift.Attribute]?, NoError> = .single(nil) |> then(engine.payments.getStarGiftUpgradeAttributes(giftId: source.id))
        let collection = engine.payments.cachedStarGifts() |> map { [id = source.id] items -> StarGift.Gift? in
            for case let .generic(gift) in items ?? [] where gift.id == id { return gift }
            return nil
        } |> distinctUntilChanged
        let state = combineLatest(owned, models, collection, source.appearance) |> deliverOnMainQueue
        return state.start(next: { emit(LoomAppDataUpdate(source.state($0.0, $0.1, $0.2))) }).dispose
    }
    func craft(_ source: LoomAppDataAccountHooks.CraftSource, _ ids: [String], _ call: LoomCall) {
        func reply(_ value: Value) { call.send("crafted", [value]) }
        let selected = ids.compactMap(source.item), refs = selected.compactMap(\.reference)
        guard refs.count == ids.count, let first = selected.first, case let .unique(gift) = first.gift else { return reply(["outcome": "error", "kind": "generic"]) }
        guard gift.giftAddress == nil || source.allowMinted else { return reply(["outcome": "error", "kind": "firstSlot"]) }
        guard source.busy(true) else { return }
        func consume() {
            source.craft.removeGifts(references: refs)
            source.profile.removeStarGifts(references: refs + ids.map { .slug(slug: $0) })
            Queue.mainQueue().after(1) { [weak craft = source.craft] in craft?.reload() }
        }
        _ = (source.craft.craft(references: refs) |> deliverOnMainQueue).startStandalone(next: { result in
            consume()
            source.profile.insertStarGifts(gifts: [result])
            let item = source.finish(result)
            reply(item.isNull ? ["outcome": "error", "kind": "generic"] : ["outcome": "success", "gift": item])
        }, error: { error in
            _ = source.busy(false)
            switch error {
            case .craftFailed:
                consume()
                _ = source.finish(nil)
                reply(["outcome": "fail"])
            case let .tooEarly(delay): reply(["outcome": "error", "kind": "tooEarly", "value": .integer(delay), "now": .int(source.now())])
            case .unavailable: reply(["outcome": "error", "kind": "unavailable"])
            case .generic: reply(["outcome": "error", "kind": "generic"])
            }
        })
    }
    final class RecipientGifts {
        let owned: ProfileGiftsContext
        var available: [String: StarGift.Gift] = [:], transferable: [String: ProfileGiftsContext.State.StarGift] = [:]
        init(_ account: Account) { owned = ProfileGiftsContext(account: account, peerId: account.peerId, filter: [.unique, .displayed, .hidden]) }
        func transfer(_ key: String, from account: PeerId, to peer: PeerId) -> Signal<Never, TransferStarGiftError> {
            guard let gift = transferable[key], case let .unique(unique) = gift.gift else { return .fail(.generic) }
            return owned.transferStarGift(prepaid: (gift.transferStars ?? 0) == 0, reference: gift.reference ?? .peer(peerId: account, id: unique.id), peerId: peer)
        }
    }
    func catalog(_ key: ObjectIdentifier, _ assets: LoomAppDataAccountHooks.GiftCatalog, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        typealias Recipient = EngineItem.Peer
        let id = assets.recipient, account = engine.account.peerId, scope = RecipientGifts(engine.account), jobs = DisposableSet()
        giftCatalogs[key] = scope
        let recipient = engine.data.subscribe(Recipient.Peer(id: id), Recipient.Birthday(id: id), Recipient.DisallowedGifts(id: id))
        let state = combineLatest(recipient, engine.payments.cachedStarGifts(), scope.owned.state, assets.appearance)
        var cached: [StarGift.Gift] = []
        jobs.add(engine.peers.fetchAndUpdateCachedPeerData(peerId: id).startStrict())
        jobs.add(engine.payments.keepStarGiftsUpdated().startStrict())
        jobs.add((state |> deliverOnMainQueue).start(next: { [avatar = hooks.avatarName] recipient, gifts, owned, _ in
            guard let peer = recipient.0 else { return }
            let denied: TelegramDisallowedGifts = id == account ? [] : recipient.2 ?? [], (name, products) = assets.prepare(peer, denied)
            if let gifts { cached = gifts.compactMap { if case let .generic(gift) = $0 { return gift } else { return nil } } }
            scope.available.removeAll(keepingCapacity: true)
            scope.transferable.removeAll(keepingCapacity: true)
            let rows = cached.compactMap { gift -> Value? in
                let item = "stars.\(gift.id)"
                guard scope.available[item] == nil, case let .record(card) = assets.card(item, gift) else { return nil }
                scope.available[item] = gift
                return .record(card.merging(["birthday": .bool(gift.flags.contains(.isBirthdayGift)), "limit": .integer(gift.perUserLimit?.total ?? 0)]))
            }
            var seen = Set<Int64>()
            let collectibles = owned.filteredGifts.compactMap { gift -> Value? in
                guard case let .unique(unique) = gift.gift, seen.insert(unique.id).inserted else { return nil }
                let item = "owned.\(unique.id)"
                if !denied.contains(.unique) { scope.transferable[item] = gift }
                return assets.collectible(item, gift)
            }
            emit(LoomAppDataUpdate(["ready": true, "peerId": .peerKey(id), "peerName": .string(name), "avatar": .string(avatar(id)),
                "user": .bool(id.namespace == Namespaces.Peer.CloudUser), "channel": .bool(id.namespace == Namespaces.Peer.CloudChannel),
                "birthMonth": .optionalInt(recipient.1?.month), "birthDay": .optionalInt(recipient.1?.day),
                "rejectsAll": .bool(denied == .All), "noPremium": .bool(denied.contains(.premium)),
                "noLimited": .bool(denied.contains(.limited)), "noUnlimited": .bool(denied.contains(.unlimited)), "noUnique": .bool(denied.contains(.unique)),
                "products": .list(products), "gifts": .list(rows), "collectibles": .list(collectibles)]))
        }))
        return { [weak self] in
            jobs.dispose()
            if self?.giftCatalogs[key] === scope { self?.giftCatalogs[key] = nil }
        }
    }
}

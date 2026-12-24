import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class LoomAppDataAffiliateStore {
    static let sorts: [(String, EngineSuggestedStarRefBotsContext.SortMode)] = [("date", .date), ("profitability", .profitability), ("revenue", .revenue)]
    let suggested: [String: EngineSuggestedStarRefBotsContext], connected: EngineConnectedStarRefBotsContext?
    private(set) var items: [EngineSuggestedStarRefBotsContext.Item] = []
    init(engine: TelegramEngine, peerId: PeerId, demo: Bool) {
        suggested = Dictionary(uniqueKeysWithValues: Self.sorts.map { ($0.0, engine.peers.suggestedStarRefBots(id: peerId, sortMode: $0.1)) })
        connected = demo ? nil : engine.peers.connectedStarRefBots(id: peerId)
    }
    func remember(_ items: [EngineSuggestedStarRefBotsContext.Item]) { self.items = items }
}

final class LoomAppDataWeakAffiliateStore {
    weak var store: LoomAppDataAffiliateStore?
    init(_ store: LoomAppDataAffiliateStore) { self.store = store }
}

extension LoomAppDataAccountBackend {
    private static func months(_ value: Int32?) -> Value { .int(Int(value ?? .max)) }
    private static func amount(_ value: StarsAmount?) -> Value {
        let value = value ?? .zero
        return .record(["whole": .integer(value.value), "nanos": .integer(value.nanos)])
    }
    private func affiliateBot(_ peer: EnginePeer, _ records: LoomAppDataRecords) -> Value {
        guard case var .record(fields) = records.peer(peer, presence: nil) else { return .null }
        if case let .user(user) = peer, let count = user.subscriberCount { fields["monthlyUsers"] = .int(Int(count)) }
        return .record(fields)
    }
    private static func storeKey(_ id: PeerId, demo: Bool) -> String { "\(id.toInt64())|\(demo)" }
    private func affiliateStore(_ id: PeerId) -> LoomAppDataAffiliateStore? {
        affiliateStores[Self.storeKey(id, demo: false)]?.store ?? affiliateStores[Self.storeKey(id, demo: true)]?.store
    }
    func affiliatePrograms(_ id: PeerId, demo: Bool, _ records: LoomAppDataRecords) -> AppDataSignal {
        let key = Self.storeKey(id, demo: demo), store = affiliateStores[key]?.store ?? LoomAppDataAffiliateStore(engine: engine, peerId: id, demo: demo)
        affiliateStores = affiliateStores.filter { $0.value.store != nil }
        affiliateStores[key] = LoomAppDataWeakAffiliateStore(store)
        let connected: Signal<[EngineConnectedStarRefBotsContext.Item], NoError> = store.connected.map { context in context.state |> map { $0.items } } ?? .single([])
        let suggested: [Signal<(String, EngineSuggestedStarRefBotsContext.State), NoError>] = LoomAppDataAffiliateStore.sorts.compactMap { sort in
            store.suggested[sort.0].map { context in context.state |> map { (sort.0, $0) } }
        }
        return combineLatest(connected, combineLatest(suggested), hooks.visibility) |> map { [weak self] connected, suggested, visibility -> LoomAppDataUpdate in
            guard let self else { return .emptyUpdate }
            store.remember(suggested.flatMap { $0.1.items })
            let shown = connected.filter { visibility.isVisible($0.peer.id) }
            var lists: [String: Value] = [:], more: [String: Value] = [:]
            for (sort, state) in suggested {
                lists[sort] = .list(state.items.map { item in
                    .record(["bot": self.affiliateBot(item.peer, records), "commission": .integer(item.program.commissionPermille),
                             "months": Self.months(item.program.durationMonths), "revenue": Self.amount(item.program.dailyRevenuePerUser)])
                })
                more[sort] = .bool(state.nextOffset != nil)
            }
            return LoomAppDataUpdate([ "connected": .list(shown.map { item in
                    .record(["bot": self.affiliateBot(item.peer, records), "commission": .integer(item.commissionPermille), "months": Self.months(item.durationMonths),
                             "url": .string(item.url), "participants": .integer(item.participants)])
                }), "suggested": .record(LoomRecord(lists)), "more": .record(LoomRecord(more)),
            ], native: (connected.map(\.peer) + suggested.flatMap { $0.1.items.map(\.peer) }).map { $0._asPeer() })
        }
    }
    func affiliateProgram(_ id: PeerId, bot botId: PeerId, _ records: LoomAppDataRecords) -> AppDataSignal {
        let listed = affiliateStore(id)?.items.first { $0.peer.id == botId }
        let program: Signal<TelegramStarRefProgram?, NoError> = listed.map { .single($0.program) }
            ?? engine.data.get(EngineItem.Peer.StarRefProgram(id: botId))
        let peers = engine.data.get(EngineItem.Peer.Peer(id: botId), EngineItem.Peer.Peer(id: id))
        return combineLatest(program, peers) |> map { [weak self] program, peers -> LoomAppDataUpdate in
            guard let self, let program, let bot = listed?.peer ?? peers.0 else { return .emptyUpdate }
            return LoomAppDataUpdate(["bot": self.affiliateBot(bot, records), "peer": peers.1.map { records.peer($0, presence: nil) } ?? .null,
                "commission": .integer(program.commissionPermille), "months": Self.months(program.durationMonths), "revenue": Self.amount(program.dailyRevenuePerUser),
            ], native: [bot._asPeer()] + (peers.1.map { [$0._asPeer()] } ?? []))
        }
    }
    func starRefProgram(_ id: PeerId) -> AppDataSignal {
        engine.data.subscribe(EngineItem.Peer.StarRefProgram(id: id)) |> map { program in
            LoomAppDataUpdate(.record(["program": program.map { program in
                .record(["commission": .integer(program.commissionPermille), "months": .optionalInt(program.durationMonths), "endDate": .optionalInt(program.endDate)])
            } ?? .null]))
        } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
    }
    func affiliateTargets(_ records: LoomAppDataRecords) -> AppDataSignal {
        engine.peers.getPossibleStarRefBotTargets()
        |> map { peers in LoomAppDataUpdate(.list(peers.map { records.peer($0, presence: nil) }), native: peers.map { $0._asPeer() }) }
    }
    func moreAffiliatePrograms(_ id: PeerId, sort: String) { affiliateStore(id)?.suggested[sort]?.loadMore() }
    func leaveAffiliateProgram(_ id: PeerId, url: String) { affiliateStores[Self.storeKey(id, demo: false)]?.store?.connected?.remove(url: url) }
    func setStarRefProgram(_ id: PeerId, _ requestAction: LoomActionRequest) {
        guard case .setStarRefProgram(_, let inputCommission, let inputMonths) = requestAction.fields else { return }
        let program = inputCommission.map { (commissionPermille: Int32(clamping: $0), durationMonths: inputMonths.map { Int32(clamping: $0) }) }
        _ = engine.peers.updateStarRefProgram(id: id, program: program).startStandalone()
    }
    func connectAffiliate(_ id: PeerId, bot botId: PeerId, _ call: LoomCall) {
        complete(call, engine.peers.connectStarRefBot(id: id, botId: botId) |> take(1), value: { item in
            .record(["url": .string(item.url), "participants": .integer(item.participants), "commission": .integer(item.commissionPermille),
                     "months": Self.months(item.durationMonths)])
        })
    }
}

import InputDataUI
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class AffiliatePage: LoomBoundLibrary, LoomPageBackend {
    final class Store {
        static let sorts: [(String, EngineSuggestedStarRefBotsContext.SortMode)] = [("date", .date), ("profitability", .profitability), ("revenue", .revenue)]
        let suggested: [String: EngineSuggestedStarRefBotsContext], connected: EngineConnectedStarRefBotsContext?
        var items: [EngineSuggestedStarRefBotsContext.Item] = []
        init(engine: TelegramEngine, peerId: EnginePeer.Id, demo: Bool) {
            suggested = Dictionary(uniqueKeysWithValues: Self.sorts.map { ($0.0, engine.peers.suggestedStarRefBots(id: peerId, sortMode: $0.1)) })
            connected = demo ? nil : engine.peers.connectedStarRefBots(id: peerId)
        }
    }
    struct Weak { weak var store: Store? }
    private(set) static var stores: [String: Weak] = [:]

    init?(_: LoomScreenArguments) {}
    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("page") { self } }

    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let values: AppDataSignal
        switch read.fields {
        case let .affiliatePrograms(text, demo):
            guard let id = backend.peerId(text) else { return nil }
            values = backend.visible(id, Signal { subscriber in
                let key = Self.key(id, demo: demo, backend), store = Self.stores[key]?.store ?? Store(engine: backend.engine, peerId: id, demo: demo)
                Self.stores = Self.stores.filter { $0.value.store != nil }
                Self.stores[key] = Weak(store: store)
                return Self.programs(store, backend).start(next: subscriber.putNext)
            } |> runOn(.mainQueue()))
        case let .affiliateProgram(text, botText):
            guard let id = backend.peerId(text), let bot = backend.peerId(botText) else { return nil }
            values = backend.visible(id, Self.program(id, bot: bot, backend))
        case let .starRefProgram(text):
            guard let id = backend.peerId(text) else { return nil }
            values = backend.visible(id, backend.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.StarRefProgram(id: id)) |> map { LoomAppDataUpdate(Self.record($0)) } |> distinctUntilChanged(isEqual: { $0.value == $1.value }))
        case .affiliateTargets:
            values = backend.engine.peers.getPossibleStarRefBotTargets() |> map { peers in LoomAppDataUpdate(.list(peers.map(backend.peerRecord)), native: peers.map { $0._asPeer() }) }
        default: return nil
        }
        return (values |> deliverOnMainQueue).start(next: emit).dispose
    }

    func perform(_ action: LoomActionRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case let .moreAffiliatePrograms(peer, sort): visible(peer, backend) { Self.store($0, backend)?.suggested[sort]?.loadMore() }
        case let .leaveAffiliateProgram(peer, url): visible(peer, backend) { Self.stores[Self.key($0, demo: false, backend)]?.store?.connected?.remove(url: url) }
        default: return false
        }
        return true
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch write.fields {
        case let .connectAffiliate(peer, botText):
            guard let bot = backend.peerId(botText) else { call.fail("invalid"); return true }
            visible(peer, backend, call) {
                backend.complete(call, backend.engine.peers.connectStarRefBot(id: $0, botId: bot) |> take(1), value: { item in
                    .record(["url": .string(item.url), "participants": .integer(item.participants), "commission": .integer(item.commissionPermille), "months": Self.months(item.durationMonths)])
                })
            }
        case let .setStarRefProgram(peer, commission, months):
            let program = commission.map { (commissionPermille: Int32(clamping: $0), durationMonths: months.map { Int32(clamping: $0) }) }
            visible(peer, backend, call) { id in
                let saved = backend.engine.data.get(TelegramEngine.EngineData.Item.Peer.StarRefProgram(id: id)) |> map(Self.record)
                _ = (backend.engine.peers.updateStarRefProgram(id: id, program: program) |> map { _ in Value.null } |> then(saved) |> deliverOnMainQueue).startStandalone(next: { call.reply($0) })
            }
        default: return false
        }
        return true
    }

    private func visible(_ peer: String, _ backend: LoomAppDataAccountBackend, _ call: LoomCall? = nil, _ step: @escaping (EnginePeer.Id) -> Void) {
        guard let id = backend.peerId(peer) else { call?.fail("invalid"); return }
        call?.waiveTimeout()
        backend.whenVisible(id, otherwise: { call?.fail("hidden") }) { step(id) }
    }

    private static func record(_ program: TelegramStarRefProgram?) -> Value {
        .record(["program": program.map { .record(["commission": .integer($0.commissionPermille), "months": .optionalInt($0.durationMonths), "endDate": .optionalInt($0.endDate)]) } ?? .null])
    }

    private static func months(_ value: Int32?) -> Value { .int(Int(value ?? .max)) }
    private static func amount(_ value: StarsAmount?) -> Value { .record(["whole": .integer(value?.value ?? 0), "nanos": .integer(value?.nanos ?? 0)]) }
    private static func key(_ id: EnginePeer.Id, demo: Bool, _ backend: LoomAppDataAccountBackend) -> String { "\(backend.engine.account.peerId.toInt64())|\(id.toInt64())|\(demo)" }
    private static func store(_ id: EnginePeer.Id, _ backend: LoomAppDataAccountBackend) -> Store? { stores[key(id, demo: false, backend)]?.store ?? stores[key(id, demo: true, backend)]?.store }

    private static func bot(_ peer: EnginePeer, _ backend: LoomAppDataAccountBackend) -> Value {
        guard case var .record(fields) = backend.peerRecord(peer) else { return .null }
        if case let .user(user) = peer, let count = user.subscriberCount { fields["monthlyUsers"] = .int(Int(count)) }
        return .record(fields)
    }

    private static func programs(_ store: Store, _ backend: LoomAppDataAccountBackend) -> AppDataSignal {
        let connected: Signal<[EngineConnectedStarRefBotsContext.Item], NoError> = store.connected.map { $0.state |> map { $0.items } } ?? .single([])
        let suggested = Store.sorts.compactMap { sort in store.suggested[sort.0].map { $0.state |> map { (sort.0, $0) } } }
        return combineLatest(connected, combineLatest(suggested), backend.hooks.visibility) |> map { connected, suggested, visibility in
            store.items = suggested.flatMap { $0.1.items }
            var lists: [String: Value] = [:], more: [String: Value] = [:]
            for (sort, state) in suggested {
                lists[sort] = .list(state.items.map { .record(["bot": bot($0.peer, backend), "commission": .integer($0.program.commissionPermille), "months": months($0.program.durationMonths), "revenue": amount($0.program.dailyRevenuePerUser)]) })
                more[sort] = .bool(state.nextOffset != nil)
            }
            let joined = connected.filter { visibility.isVisible($0.peer.id) }.map { Value.record(["bot": bot($0.peer, backend), "commission": .integer($0.commissionPermille), "months": months($0.durationMonths), "url": .string($0.url), "participants": .integer($0.participants)]) }
            return LoomAppDataUpdate(["connected": .list(joined), "suggested": .record(LoomRecord(lists)), "more": .record(LoomRecord(more))], native: (connected.map(\.peer) + store.items.map(\.peer)).map { $0._asPeer() })
        }
    }

    private static func program(_ id: EnginePeer.Id, bot botId: EnginePeer.Id, _ backend: LoomAppDataAccountBackend) -> AppDataSignal {
        let data = backend.engine.data, listed = store(id, backend)?.items.first { $0.peer.id == botId }
        let program: Signal<TelegramStarRefProgram?, NoError> = listed.map { .single($0.program) } ?? data.get(TelegramEngine.EngineData.Item.Peer.StarRefProgram(id: botId))
        return combineLatest(program, data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: botId), TelegramEngine.EngineData.Item.Peer.Peer(id: id))) |> map { program, peers in
            guard let program, let shown = listed?.peer ?? peers.0 else { return .emptyUpdate }
            return LoomAppDataUpdate(["bot": bot(shown, backend), "peer": peers.1.map(backend.peerRecord) ?? .null, "commission": .integer(program.commissionPermille), "months": months(program.durationMonths), "revenue": amount(program.dailyRevenuePerUser)],
                                     native: [shown._asPeer()] + (peers.1.map { [$0._asPeer()] } ?? []))
        }
    }
}

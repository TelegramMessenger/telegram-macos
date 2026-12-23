import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LoomGiftAlbumHost: AnyObject {
    typealias Gift = ProfileGiftsContext.State.StarGift
    var peerId: PeerId { get }
    var profile: ProfileGiftsContext? { get }
    var limit: Int32 { get }
    var refresh: (() -> Void)? { get set }
    var select: ((Int32) -> Void)? { get set }
    var album: Int32 { get set }
    var appearance: Signal<Void, NoError> { get }
    func bind(_ call: LoomCall)
    func creator(_ peer: EnginePeer?) -> Bool
    func artwork(_ peer: EnginePeer?, _ items: [StarGiftCollection], _ keys: Set<String>, _ options: LoomRecord) -> LoomRecord
    func card(_ gift: Gift, _ key: String) -> Value
    func edit(_ id: Int32, _ apply: @escaping ([Gift], [Gift]) -> Void)
    func openGift(_ option: Gift, _ giftKey: String, _ toPeer: EnginePeer, _ folder: ProfileGiftsContext, _ call: LoomCall)
    func wear(_ option: Gift, _ peer: EnginePeer)
    func transfer(_ option: Gift, _ folder: ProfileGiftsContext, _ call: LoomCall, _ send: @escaping (Bool, PeerId) -> Signal<Never, TransferStarGiftError>?)
}

final class GiftAlbums {
    private let engine: TelegramEngine
    private let host: any LoomGiftAlbumHost
    private let emit: (LoomAppDataUpdate) -> Void
    private let all: ProfileGiftsContext
    private let albums: ProfileGiftsCollectionsContext
    private let subscriptions = DisposableDict<Int32>()
    private let jobs = DisposableSet()
    private var peer: EnginePeer?
    private var items: [StarGiftCollection] = []
    private var states: [Int32: ProfileGiftsContext.State] = [:]
    private var folders: [Int32: ProfileGiftsContext] = [:]
    private var shown: [String: ProfileGiftsContext.State.StarGift] = [:]
    var active: ProfileGiftsContext { folders[host.album] ?? all }

    init(_ engine: TelegramEngine, _ host: any LoomGiftAlbumHost, _ emit: @escaping (LoomAppDataUpdate) -> Void) {
        (self.engine, self.host, self.emit) = (engine, host, emit)
        all = host.profile ?? ProfileGiftsContext(account: engine.account, peerId: host.peerId)
        albums = ProfileGiftsCollectionsContext(account: engine.account, peerId: host.peerId, allGiftsContext: all)
    }

    func start() {
        host.select = { [weak self] id in self?.select(id) }
        host.refresh = { [weak self] in self?.publish() }
        let user = engine.data.subscribe(EngineItem.Peer.Peer(id: host.peerId))
        jobs.add(subscriptions)
        jobs.add(combineLatest(queue: .mainQueue(), all.state, user, albums.state, host.appearance).startStrict(next: { [weak self] gifts, peer, list, _ in
            guard let self else { return }
            states[-1] = gifts
            self.peer = peer
            items = list.collections
            let ids = Set(items.map(\.id))
            for id in Array(folders.keys) where !ids.contains(id) {
                subscriptions.set(nil, forKey: id)
                folders[id] = nil
                states[id] = nil
            }
            for id in ids where folders[id] == nil {
                let folder = albums.giftsContextForCollection(id: id)
                folders[id] = folder
                subscriptions.set((folder.state |> deliverOnMainQueue).start(next: { [weak self] snapshot in
                    guard let self, folders[id] != nil else { return }
                    states[id] = snapshot
                    publish()
                }), forKey: id)
            }
            select(host.album)
        }))
    }

    func stop() { jobs.dispose() }
    deinit { stop() }

    private func select(_ id: Int32) {
        let adding = id == .max && !items.isEmpty && items.count < host.limit && (peer?.id == engine.account.peerId || host.creator(peer))
        host.album = folders[id] != nil || adding ? id : -1
        publish()
    }

    private func publish() {
        guard let root = states[-1] else { return }
        let selected = host.album
        let state = states[selected] ?? root
        let gifts = selected == .max ? [] : (states[selected]?.filteredGifts ?? [])
        shown.removeAll(keepingCapacity: true)
        let cards: [Value] = gifts.enumerated().map { index, gift in
            let id: Int64
            switch gift.gift {
            case let .generic(item): id = item.id
            case let .unique(item): id = item.id
            }
            let key = "\(id)_\(gift.date)_\(index)"
            shown[key] = gift
            guard case let .record(card) = host.card(gift, key) else { return .null }
            let unique: Bool
            if case .unique = gift.gift { unique = true } else { unique = false }
            return .record(card.merging(["hasReference": .bool(gift.reference != nil), "isUnique": .bool(unique),
                                         "collectionIds": .list((gift.collectionIds ?? []).map { .integer($0) })]))
        }
        let mine = peer?.id == engine.account.peerId
        let filter = LoomAppDataAccountBackend.filters.mapValues { Value.bool(state.filter.contains($0)) }
        let options: LoomRecord = ["own": .bool(mine), "notify": root.notificationsEnabled.map(Value.bool) ?? .null,
            "selectedCollection": .integer(selected), "sorting": .string(state.sorting == .value ? "value" : "date"),
            "filter": peer == nil ? .null : .record(LoomRecord(filter))]
        let fields = host.artwork(peer, items, Set(shown.keys), options)
        let collections: [Value] = items.map { item in
            ["id": .integer(item.id), "title": .string(item.title), "hasIcon": .bool(item.icon != nil),
             "giftCount": .optionalInt(states[item.id]?.gifts.count)]
        }
        let worn: Value
        if case let .starGift(id, _, _, _, _, _, _, _, _)? = peer?.emojiStatus?.content { worn = .string(String(id)) }
        else { worn = .null }
        let loading: Bool
        if case .loading = state.dataState { loading = true } else { loading = false }
        emit(LoomAppDataUpdate(.record(fields.merging([
            "ready": true, "loading": .bool(loading), "ownProfile": .bool(mine), "creator": .bool(host.creator(peer)),
            "addressName": .optionalString(peer?.addressName), "selectedCollection": .integer(selected),
            "count": .integer(root.count ?? 0), "collectionsLimit": .integer(host.limit), "allGiftCount": .int(root.gifts.count),
            "collections": .list(collections), "wornGiftId": worn, "gifts": .list(cards)
        ]))))
    }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        switch requestAction.fields {
        case .selectCollection(let number):
            let id = Int32(clamping: number)
            select(id)
        case .createCollection(let key, let inputGiftKey):
            let gift = inputGiftKey.flatMap { shown[$0] }
            jobs.add((albums.createCollection(title: key, starGifts: gift.map { [$0] } ?? []) |> deliverOnMainQueue).start(next: { [weak self] created in
                guard let self, let id = created?.id else { return }
                host.album = id
                publish()
            }))
        case .renameCollection(let number, let inputTitle):
            let id = Int32(clamping: number)
            jobs.add(albums.renameCollection(id: id, title: inputTitle).start())
        case .deleteCollection(let number):
            let id = Int32(clamping: number)
            jobs.add(albums.deleteCollection(id: id).start())
        case .reorderCollections(let inputOrder):
            let order = (inputOrder).compactMap { $0.asInt.flatMap(Int32.init(exactly:)) }
            guard Set(order) == Set(folders.keys), order.count == folders.count else { return }
            jobs.add(albums.reorderCollections(order: order).start())
        case .editGiftCollection(let number):
            let id = Int32(clamping: number)

            host.edit(id) { [weak self] added, removed in
                guard let self else { return }
                var changes: [ProfileGiftsCollectionsContext.UpdateAction] = []
                if !added.isEmpty { changes.append(.addGifts(added)) }
                if !removed.isEmpty { changes.append(.removeGifts(removed.compactMap(\.reference))) }
                jobs.add(albums.updateCollection(id: id, actions: changes).startStrict(next: { [weak self] _ in self?.host.profile?.reload() }))
            }
        case .toggleMembership(let number, let inputGiftKey):
            let id = Int32(clamping: number)

            guard let gift = shown[inputGiftKey], let ref = gift.reference else { return }
            if gift.collectionIds?.contains(id) == true { jobs.add(albums.removeGifts(id: id, gifts: [ref]).start()) }
            else { jobs.add(albums.addGifts(id: id, gifts: [gift]).start()) }
        case .setNotifications(let enabled):
            guard let peer else { return }
            _ = engine.payments.toggleStarGiftsNotifications(peerId: peer.id, enabled: enabled).startStandalone()
            states[-1]?.notificationsEnabled = enabled
            publish()
        case .receivedGift(let key): if let gift = shown[key], let peer { host.openGift(gift, key, peer, active, call) }
        case .toggleWear(let key): if let gift = shown[key], let peer { host.wear(gift, peer) }
        case .toggleSaved(let key):
            if let key, let gift = shown[key], let ref = gift.reference { active.updateStarGiftAddedToProfile(reference: ref, added: !gift.savedToProfile) }
        case .presentTransfer(let key):
            guard let gift = shown[key], let ref = gift.reference else { return }
            host.transfer(gift, active, call) { [weak self] in self?.active.transferStarGift(prepaid: $0, reference: ref, peerId: $1) }
        case .togglePin(let key):
            guard let gift = shown[key], let ref = gift.reference else { return }
            var pinned = states[-1]?.gifts.filter(\.pinnedToTop).compactMap(\.reference) ?? []
            if gift.pinnedToTop { pinned.removeAll { $0 == ref } } else { pinned.insert(ref, at: 0) }
            active.updatePinnedToTopStarGifts(references: Array(pinned.prefix(6)))
        default: break
        }
    }
}

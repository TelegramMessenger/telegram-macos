import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme

final class GiftAlbums {
    private let engine: TelegramEngine
    private let page: GiftAlbumAssets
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
    private var active: ProfileGiftsContext { folders[page.album] ?? all }

    init(_ page: GiftAlbumAssets, _ emit: @escaping (LoomAppDataUpdate) -> Void) {
        (engine, self.page, self.emit) = (page.context.engine, page, emit)
        all = page.profile ?? ProfileGiftsContext(account: engine.account, peerId: page.peerId)
        albums = ProfileGiftsCollectionsContext(account: engine.account, peerId: page.peerId, allGiftsContext: all)
    }

    func start() {
        let user = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: page.peerId))
        jobs.add(subscriptions)
        jobs.add(combineLatest(queue: .mainQueue(), all.state, user, albums.state, appearanceSignal).startStrict(next: { [weak self] gifts, peer, list, _ in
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
            select(page.album)
        }))
    }

    func stop() { jobs.dispose() }
    deinit { stop() }

    func select(_ id: Int32) {
        let adding = id == .max && !items.isEmpty && items.count < page.limit && (peer?.id == engine.account.peerId || page.creator(peer))
        page.album = folders[id] != nil || adding ? id : -1
        publish()
    }

    func publish() {
        guard let root = states[-1] else { return }
        let selected = page.album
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
            guard case let .record(card) = page.card(gift, key) else { return .null }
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
        let fields = page.artwork(peer, items, Set(shown.keys), options)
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
            "ready": true, "loading": .bool(loading), "ownProfile": .bool(mine), "creator": .bool(page.creator(peer)),
            "addressName": .optionalString(peer?.addressName), "selectedCollection": .integer(selected),
            "count": .integer(root.count ?? 0), "collectionsLimit": .integer(page.limit), "allGiftCount": .int(root.gifts.count),
            "collections": .list(collections), "wornGiftId": worn, "gifts": .list(cards), "filter": .record(LoomRecord(filter))
        ]))))
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall) -> Bool {
        switch action.fields {
        case .loadInventory, .sortInventory, .filterInventory: LoomAppDataAccountBackend.arrange(active, action)
        case .selectCollection(let number):
            let id = Int32(clamping: number)
            select(id)
        case .createCollection(let key, let inputGiftKey):
            let gift = inputGiftKey.flatMap { shown[$0] }
            jobs.add((albums.createCollection(title: key, starGifts: gift.map { [$0] } ?? []) |> deliverOnMainQueue).start(next: { [weak self] created in
                guard let self, let id = created?.id else { return }
                page.album = id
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
            guard Set(order) == Set(folders.keys), order.count == folders.count else { break }
            jobs.add(albums.reorderCollections(order: order).start())
        case .editGiftCollection(let number):
            let id = Int32(clamping: number)
            page.edit(id) { [weak self] added, removed in
                guard let self else { return }
                var changes: [ProfileGiftsCollectionsContext.UpdateAction] = []
                if !added.isEmpty { changes.append(.addGifts(added)) }
                if !removed.isEmpty { changes.append(.removeGifts(removed.compactMap(\.reference))) }
                jobs.add(albums.updateCollection(id: id, actions: changes).startStrict(next: { [weak self] _ in self?.page.profile?.reload() }))
            }
        case .toggleMembership(let number, let inputGiftKey):
            let id = Int32(clamping: number)
            guard let gift = shown[inputGiftKey], let ref = gift.reference else { break }
            if gift.collectionIds?.contains(id) == true { jobs.add(albums.removeGifts(id: id, gifts: [ref]).start()) }
            else { jobs.add(albums.addGifts(id: id, gifts: [gift]).start()) }
        case .setNotifications(let enabled):
            guard let peer else { break }
            _ = engine.payments.toggleStarGiftsNotifications(peerId: peer.id, enabled: enabled).startStandalone()
            states[-1]?.notificationsEnabled = enabled
            publish()
        case .receivedGift(let key): if let gift = shown[key], let peer { page.openGift(gift, key, peer, active, call) }
        case .toggleWear(let key): if let gift = shown[key], let peer { page.wear(gift, peer) }
        case .toggleSaved(let key):
            if let key, let gift = shown[key], let ref = gift.reference { active.updateStarGiftAddedToProfile(reference: ref, added: !gift.savedToProfile) }
        case .presentTransfer(let key):
            guard let gift = shown[key], let ref = gift.reference else { break }
            page.transfer(gift, active, call) { [weak self] in self?.active.transferStarGift(prepaid: $0, reference: ref, peerId: $1) }
        case .togglePin(let key):
            guard let gift = shown[key], let ref = gift.reference else { break }
            var pinned = states[-1]?.gifts.filter(\.pinnedToTop).compactMap(\.reference) ?? []
            if gift.pinnedToTop { pinned.removeAll { $0 == ref } } else { pinned.insert(ref, at: 0) }
            active.updatePinnedToTopStarGifts(references: Array(pinned.prefix(6)))
        default: return false
        }
        return true
    }
}

import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

final class GiftAlbums {
    private let engine: TelegramEngine
    private let page: GiftAlbumAssets
    private let emit: (LoomAppDataUpdate) -> Void
    private let all: ProfileGiftsContext
    private let albums: ProfileGiftsCollectionsContext
    private let subscriptions = DisposableDict<Int32>()
    private let jobs = DisposableSet()
    private let fetching = MetaDisposable()
    private lazy var pins = PinQueue<StarGiftReference>(fetch: { [weak self] done in
        guard let self else { return }
        let list = ProfileGiftsContext(account: engine.account, peerId: page.peerId)
        fetching.set((list.state |> filter { $0.dataState != .loading } |> take(1) |> map { Optional($0.gifts.filter(\.pinnedToTop).compactMap(\.reference)) }
            |> timeout(10, queue: .mainQueue(), alternate: .single(nil)) |> deliverOnMainQueue |> afterDisposed { withExtendedLifetime(list) {} }).start(next: done))
    }, write: { [weak self] in self?.all.updatePinnedToTopStarGifts(references: $0) })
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
        jobs.add(fetching)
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
            let key = "\(gift.gift.id)_\(gift.date)_\(index)"
            shown[key] = gift
            guard case let .record(card) = page.card(gift, key) else { return .null }
            return .record(card.merging(["hasReference": .bool(gift.reference != nil), "isUnique": .bool(gift.gift.unique != nil), "slug": .optionalString(gift.gift.unique?.slug),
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
        var worn = Value.null
        if case let .starGift(id, _, _, _, _, _, _, _, _)? = peer?.emojiStatus?.content { worn = .string(String(id)) }
        emit(LoomAppDataUpdate(.record(fields.merging([
            "ready": true, "loading": .bool(state.dataState == .loading), "ownProfile": .bool(mine), "creator": .bool(page.creator(peer)),
            "addressName": .optionalString(peer?.addressName), "selectedCollection": .integer(selected),
            "count": .integer(root.count ?? 0), "collectionsLimit": .integer(page.limit), "allGiftCount": .int(root.gifts.count), "pinnedCount": .int(root.gifts.filter(\.pinnedToTop).count),
            "collections": .list(collections), "wornGiftId": worn, "gifts": .list(cards), "filter": .record(LoomRecord(filter))
        ]))))
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall) -> Bool {
        guard case let .toggleMembership(number, key) = write.fields, let id = Int32(exactly: number) else { return false }
        guard let folder = folders[id], let gift = shown[key], let ref = gift.reference else { call.fail("cancelled"); return true }
        let change = gift.collectionIds?.contains(id) == true ? albums.removeGifts(id: id, gifts: [ref]) : albums.addGifts(id: id, gifts: [gift])
        expect(change) { accepted in
            if !accepted { folder.reload() }
            call.reply(.bool(accepted))
        }
        return true
    }

    private func expect<T>(_ change: Signal<T?, NoError>, answered: @escaping (Bool) -> Void = { _ in }) {
        jobs.add(page.context.sayIfRefused(change |> castError(Void.self) |> mapToSignal { $0.map { .single($0) } ?? .fail(()) }, answered: answered))
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall) -> Bool {
        switch action.fields {
        case .loadInventory, .sortInventory, .filterInventory: LoomAppDataAccountBackend.arrange(active, action)
        case .selectCollection(let number): select(Int32(clamping: number))
        case .createCollection(let key, let inputGiftKey):
            expect(albums.createCollection(title: key, starGifts: inputGiftKey.flatMap { shown[$0] }.map { [$0] } ?? []) |> deliverOnMainQueue |> afterNext { [weak self] created in
                guard let self, let id = created?.id else { return }
                page.album = id
                publish()
            })
        case .renameCollection(let number, let title): expect(albums.renameCollection(id: Int32(clamping: number), title: title))
        case .deleteCollection(let number): expect(albums.deleteCollection(id: Int32(clamping: number)) |> map { $0 ? true : nil }) { [weak self] in if !$0 { self?.albums.reload() } }
        case .reorderCollections(let inputOrder):
            let order = (inputOrder).compactMap { $0.asInt.flatMap(Int32.init(exactly:)) }
            guard Set(order) == Set(folders.keys), order.count == folders.count else { break }
            expect(albums.reorderCollections(order: order) |> map { $0 ? true : nil }) { [weak self] in if !$0 { self?.albums.reload() } }
        case .editGiftCollection(let number):
            let id = Int32(clamping: number)
            page.edit(id) { [weak self] added, removed in
                guard let self else { return }
                var changes: [ProfileGiftsCollectionsContext.UpdateAction] = []
                if !added.isEmpty { changes.append(.addGifts(added)) }
                if !removed.isEmpty { changes.append(.removeGifts(removed.compactMap(\.reference))) }
                expect(albums.updateCollection(id: id, actions: changes) |> afterNext { [weak self] _ in self?.page.profile?.reload() }) { [weak self] in if !$0 { self?.folders[id]?.reload() } }
            }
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
            pins.toggle(ref, pin: !gift.pinnedToTop) { [weak self] in if !$0, let self { _ = page.context.sayIfRefused(Signal<Never, Void>.fail(())) } }
        default: return false
        }
        return true
    }
}

import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension PeerInvitationImportersContext: @retroactive LoomScreenLibrary {}

extension LoomAppDataAccountBackend {
    func invites(_ requestRead: LoomReadRequest, _ records: LoomAppDataRecords) -> AppDataSignal? {
        switch requestRead.fields {
        case .peerList(let inputIds):
            let ids = (inputIds).compactMap { Int64($0.text) }.map(PeerId.init), me = engine.account.peerId
            return combineLatest(engine.data.subscribe(EngineDataList(ids.map { EngineItem.Peer.Peer(id: $0) })), hooks.visibility) |> map { peers, visibility in
                let shown = peers.compactMap { $0 }.filter { $0.id == me || visibility.isVisible($0.id) }
                return LoomAppDataUpdate(.list(shown.map { records.peer($0, presence: nil) }), native: shown.map { $0._asPeer() })
            }
        case .inviteLink(let inputId):
            guard let id = Int64(inputId.text).map(PeerId.init) else { return nil }
            return engine.data.subscribe(EngineItem.Peer.Peer(id: id), EngineItem.Peer.ExportedInvitation(id: id))
            |> map { [prefix = hooks.context?.meUrlPrefix ?? "https://t.me/"] peer, invitation in LoomAppDataUpdate(.string(invitation?.link ?? peer?.addressName.map { prefix + $0 } ?? "")) }
            |> distinctUntilChanged(isEqual: { $0.value == $1.value })
        default: return nil
        }
    }
    static func joinRequestsKey(_ id: PeerId, _ query: String) -> String { "\(id.toInt64())|\(query)" }
    func joinRequests(_ id: PeerId, query: String, _ records: LoomAppDataRecords) -> AppDataSignal {
        let key = Self.joinRequestsKey(id, query)
        return scoped(\.joinRequestLists[key], { backend in
            if let current = backend.joinRequestLists[key] { return current }
            let requests = backend.engine.peers.peerInvitationImporters(peerId: id, subject: .requests(query: query.isEmpty ? nil : query))
            if query.isEmpty { requests.loadMore() }
            return requests
        }) { backend, requests in
            let peer = backend.engine.data.subscribe(EngineItem.Peer.Peer(id: id))
            return combineLatest(peer, requests.state, backend.hooks.visibility) |> map { peer, state, visibility in
                var broadcast = false
                if case let .channel(channel)? = peer, case .broadcast = channel.info { broadcast = true }
                let pending = state.importers.compactMap { importer -> (EnginePeer, PeerInvitationImportersState.Importer)? in
                    guard importer.approvedBy == nil, let peer = importer.peer.peer, visibility.isVisible(peer.id) else { return nil }
                    return (EnginePeer(peer), importer)
                }
                return LoomAppDataUpdate(["query": .string(query), "hasChat": .bool(peer != nil), "broadcast": .bool(broadcast), "loaded": .bool(state.hasLoadedOnce),
                    "count": .integer(state.count), "more": .bool(state.canLoadMore), "requests": .list(pending.map { peer, importer in
                        records.namedPeer(peer, id: peer.id.toInt64(), fields: ["about": .optionalString(importer.about), "date": .integer(importer.date)])
                    }),
                ], native: pending.map { $0.0._asPeer() })
            }
        }
    }
    private static func inviteLinkStoreKey(_ id: PeerId, adminId: PeerId?) -> String {
        LoomAppDataInviteRecords.storeKey(id, adminId: adminId)
    }
    public func inviteLinkStore(_ id: PeerId, adminId: PeerId?) -> LoomAppDataInviteLinkStore {
        let key = Self.inviteLinkStoreKey(id, adminId: adminId)
        if let store = inviteLinkStores[key]?.store { return store }
        let admins = hooks.members.map { members in members(id, .admins, 0) |> map { _ in } }
        let store = LoomAppDataInviteLinkStore(engine: engine, peerId: id, adminId: adminId, admins: admins)
        inviteLinkStores = inviteLinkStores.filter { $0.value.store != nil }
        inviteLinkStores[key] = LoomAppDataWeakInviteLinkStore(store)
        return store
    }
    private func inviteLinkStore(_ id: PeerId, holding link: String) -> (LoomAppDataInviteLinkStore, ExportedInvitation)? {
        for entry in inviteLinkStores.values { if let store = entry.store, store.peerId == id, let invitation = store.current.invitation(link) { return (store, invitation) } }
        return nil
    }
    static func inviteLinkRecord(_ invitation: ExportedInvitation) -> Value { LoomAppDataInviteRecords.link(invitation) }
    func inviteLinks(_ id: PeerId, admin: PeerId?, _ records: LoomAppDataRecords) -> AppDataSignal {
        let store = inviteLinkStore(id, adminId: admin), chat = engine.data.subscribe(EngineItem.Peer.Peer(id: id))
        let creator = admin.map { engine.data.subscribe(EngineItem.Peer.Peer(id: $0)) } ?? .single(nil)
        return combineLatest(store.state, chat, creator) |> mapToSignal { [prefix = hooks.context?.meUrlPrefix ?? "https://t.me/"] state, chat, creator -> AppDataSignal in
            guard let chat else { return .complete() }
            let isAdmin = admin != nil, permanent = isAdmin || chat.addressName == nil ? state.list?.first(where: \.isPermanent) : nil
            let joined: Signal<[Peer], NoError> = permanent.map { permanent in
                store.importers(for: permanent).joined.state |> map { $0.importers.prefix(3).compactMap(\.peer.peer) }
            } ?? .single([])
            let creators = (state.creators ?? []).compactMap { creator in creator.peer.peer.map { LoomAppDataInviteRecords.Creator(peer: $0, count: creator.count) } }
            return joined |> map { joined in
                let value = LoomAppDataInviteRecords.inviteLinks(state: state, chat: chat._asPeer(), creator: creator?._asPeer(), isAdmin: isAdmin, joined: joined, creators: creators, prefix: prefix, avatar: { records.avatarName($0.id) })
                return LoomAppDataUpdate(value, native: joined + creators.map(\.peer))
            }
        }
    }
    func inviteLinkDetails(_ id: PeerId, link url: String, _ records: LoomAppDataRecords) -> AppDataSignal {
        let source: Signal<(LoomAppDataInviteLinkStore, ExportedInvitation)?, NoError>
        if let found = inviteLinkStore(id, holding: url) { source = .single(found) } else {
            source = engine.data.get(EngineItem.Peer.ExportedInvitation(id: id)) |> deliverOnMainQueue |> map { [weak self] invitation in
                guard let self, let invitation, invitation.link == url else { return nil }
                return (self.inviteLinkStore(id, adminId: nil), invitation)
            }
        }
        return source |> mapToSignal { [weak self] found -> AppDataSignal in
            guard let self, let (store, invitation) = found else { return .single(.emptyUpdate) }
            guard case let .link(_, _, _, _, _, adminId, _, _, _, _, _, _, _) = invitation else { return .single(.emptyUpdate) }
            let importers = store.importers(for: invitation), admin = self.engine.data.get(EngineItem.Peer.Peer(id: adminId))
            return combineLatest(admin, importers.joined.state, importers.requested.state, self.hooks.visibility) |> map { admin, joined, requested, visibility in
                func pack(_ state: PeerInvitationImportersState) -> LoomAppDataInviteRecords.Importers {
                    let items = state.importers.compactMap { importer in importer.peer.peer.map { LoomAppDataInviteRecords.Importer(peer: $0, date: importer.date, viaFolder: importer.joinedViaFolderLink) } }
                    return LoomAppDataInviteRecords.Importers(count: state.count, canLoadMore: state.canLoadMore, items: items)
                }
                let projected = LoomAppDataInviteRecords.inviteLinkDetails(url: url, invitation: invitation, admin: admin?._asPeer(), joined: pack(joined), requested: pack(requested), isVisible: visibility.isVisible, avatar: { records.avatarName($0.id) })
                return LoomAppDataUpdate(projected.value, native: projected.native)
            }
        }
    }
    func moreInviteImporters(_ id: PeerId, link: String, requested: Bool) {
        guard let (store, invitation) = inviteLinkStore(id, holding: link) else { return }
        let importers = store.importers(for: invitation)
        (requested ? importers.requested : importers.joined).loadMore()
    }
    func moreInviteLinks(_ id: PeerId, admin: PeerId?) {
        let store = inviteLinkStore(id, adminId: admin)
        if store.current.canLoadMore { store.loadNext() }
    }
    func writeInviteLink(_ id: PeerId, _ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        switch requestWrite.fields {
        case .revokeInviteLink(_, let link):
            if link.isEmpty {
                complete(call, engine.peers.revokePersistentPeerExportedInvitation(peerId: id) |> ignoreValues)
                return
            }
            let revoke = inviteLinkStore(id, holding: link).map { store, _ in
                guard store.adminId != nil else { return store.revoke(link: link) }
                return store.revoke(link: link) { [weak self] in
                    self?.inviteLinkStores[Self.inviteLinkStoreKey(id, adminId: nil)]?.store?.loadCreators()
                }
            }
            complete(call, revoke ?? (engine.peers.revokePeerExportedInvitation(peerId: id, link: link) |> ignoreValues))
        case .deleteInviteLink(_, let link):
            guard let (store, invitation) = inviteLinkStore(id, holding: link), invitation.isRevoked else { return call.fail("failed") }
            complete(call, store.delete(link: link))
        case .deleteRevokedInviteLinks(_, let inputAdminId):
            let store = inviteLinkStore(id, adminId: Int64(inputAdminId).map(PeerId.init))
            guard store.current.revokedList?.isEmpty == false else { return call.fail("failed") }
            complete(call, store.deleteAllRevoked())
        case .createInviteLink(_, let spec):
            let parsed = LoomAppDataInviteRecords.createSpec(spec)
            let create = inviteLinkStore(id, adminId: nil).create(title: parsed.title, expireDate: parsed.expireDate,
                usageLimit: parsed.usageLimit, requestNeeded: parsed.requestNeeded, pricing: parsed.pricing)
            complete(call, create |> castError(Int.self) |> mapToSignal { invitation -> Signal<String, Int> in
                guard let link = invitation?.link else { return .fail(0) }
                return .single(link)
            }, value: { .string($0) })
        case .editInviteLink(_, let link, let spec):
            let parsed = LoomAppDataInviteRecords.editSpec(spec)
            let edit: (LoomAppDataInviteLinkStore) -> Signal<Never, EditPeerExportedInvitationError> = { store in
                store.edit(link: link, title: parsed.title, expireDate: parsed.expireDate,
                           usageLimit: parsed.usageLimit, requestNeeded: parsed.requestNeeded)
            }
            guard let (store, _) = inviteLinkStore(id, holding: link) else { return call.fail("failed") }
            complete(call, edit(store) |> map { _ in true } |> then(.single(true)) |> take(1), value: { .bool($0) })
        default: call.fail("invalid")
        }
    }

    static let inviteLinkSubscriptionPeriod: Int32 = LoomAppDataInviteRecords.subscriptionPeriod
    func sendInviteLink(_ requestAction: LoomActionRequest) {
        guard case .sendInviteLink(let inputId, let inputRecipients) = requestAction.fields else { return }
        guard let id = Int64(inputId.text).map(PeerId.init) else { return }
        let recipients = (inputRecipients).compactMap { Int64($0.text) }.map(PeerId.init), account = engine.account
        _ = (inviteLinkOnce(id) |> deliverOnMainQueue).startStandalone(next: { link in
            guard !link.isEmpty else { return }
            let message = EnqueueMessage.message(text: link, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
            for recipient in recipients where recipient.namespace == Namespaces.Peer.CloudUser {
                _ = enqueueMessages(account: account, peerId: recipient, messages: [message]).startStandalone()
            }
        })
    }
    private func inviteLinkOnce(_ id: PeerId) -> Signal<String, NoError> {
        engine.data.get(EngineItem.Peer.Peer(id: id), EngineItem.Peer.ExportedInvitation(id: id))
        |> map { [prefix = hooks.context?.meUrlPrefix ?? "https://t.me/"] peer, invitation in invitation?.link ?? peer?.addressName.map { prefix + $0 } ?? "" }
    }
}

final class LoomAppDataWeakInviteLinkStore {
    weak var store: LoomAppDataInviteLinkStore?
    init(_ store: LoomAppDataInviteLinkStore) { self.store = store }
}

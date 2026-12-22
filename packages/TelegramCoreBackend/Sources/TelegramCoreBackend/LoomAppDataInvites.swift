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
        "\(id.toInt64())|\(adminId?.toInt64() ?? 0)"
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
    static func inviteLinkRecord(_ invitation: ExportedInvitation) -> Value {
        guard case let .link(link, title, isPermanent, requestApproval, isRevoked, _, date, startDate, expireDate, usageLimit, count, requestedCount, pricing) = invitation else { return .null }
        return ["url": .string(link), "title": .optionalString(title), "permanent": .bool(isPermanent), "revoked": .bool(isRevoked),
            "approval": .bool(requestApproval), "paid": .bool(pricing != nil),
            "price": pricing.map { .record(["stars": .integer($0.amount.value), "nanos": .integer($0.amount.nanos)]) } ?? .null,
            "expires": .optionalInt(expireDate), "start": .int(Int(startDate ?? date)),
            "limit": .optionalInt(usageLimit), "joined": .optionalInt(count), "requested": .optionalInt(requestedCount)]
    }
    func inviteLinks(_ id: PeerId, admin: PeerId?, _ records: LoomAppDataRecords) -> AppDataSignal {
        let store = inviteLinkStore(id, adminId: admin), chat = engine.data.subscribe(EngineItem.Peer.Peer(id: id))
        let creator = admin.map { engine.data.subscribe(EngineItem.Peer.Peer(id: $0)) } ?? .single(nil)
        return combineLatest(store.state, chat, creator) |> mapToSignal { [prefix = hooks.context?.meUrlPrefix ?? "https://t.me/"] state, chat, creator -> AppDataSignal in
            guard let chat else { return .complete() }
            let isAdmin = admin != nil, permanent = isAdmin || chat.addressName == nil ? state.list?.first(where: \.isPermanent) : nil
            let joined: Signal<[EnginePeer], NoError> = permanent.map { permanent in
                store.importers(for: permanent).joined.state |> map { $0.importers.prefix(3).compactMap { $0.peer.peer.map(EnginePeer.init) } }
            } ?? .single([])
            var broadcast = false
            if case let .channel(channel) = chat, case .broadcast = channel.info { broadcast = true }
            var bot = false
            if case let .user(user)? = creator { bot = user.botInfo != nil }
            let creators = (state.creators ?? []).compactMap { creator in creator.peer.peer.map { (EnginePeer($0), creator.count) } }
            return joined |> map { joined in
                LoomAppDataUpdate([ "ready": true, "isAdmin": .bool(isAdmin), "isChannel": .bool(broadcast), "peer": records.namedPeer(chat, id: chat.id.toInt64()),
                    "admin": creator.map { records.namedPeer($0, id: $0.id.toInt64(), fields: ["bot": .bool(bot)]) } ?? .null,
                    "totalCount": .integer(state.totalCount), "primary": permanent.map(Self.inviteLinkRecord) ?? .null,
                    "publicURL": isAdmin ? .null : chat.addressName.map { .string(prefix + $0) } ?? .null,
                    "active": state.list.map { list in .list(list.filter { $0.link != permanent?.link }.map(Self.inviteLinkRecord)) } ?? .null,
                    "revoked": .list((state.revokedList ?? []).map(Self.inviteLinkRecord)),
                    "creators": .list(creators.map { peer, count in records.namedPeer(peer, id: peer.id.toInt64(), fields: ["count": .int(Int(count))]) }),
                    "joined": .list(joined.map { .record(["key": .peerKey($0.id)]) }), "canLoadMore": .bool(state.canLoadMore),
                ], native: (joined + creators.map(\.0)).map { $0._asPeer() })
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
            guard let self, let (store, invitation) = found, case let .link(_, title, isPermanent, requestApproval, isRevoked, adminId, date, _, expireDate, usageLimit, count, _, pricing) = invitation else {
                return .single(.emptyUpdate)
            }
            let importers = store.importers(for: invitation), admin = self.engine.data.get(EngineItem.Peer.Peer(id: adminId))
            return combineLatest(admin, importers.joined.state, importers.requested.state, self.hooks.visibility) |> map { admin, joined, requested, visibility in
                func people(_ state: PeerInvitationImportersState) -> [(EnginePeer, PeerInvitationImportersState.Importer)] {
                    state.importers.compactMap { importer in importer.peer.peer.flatMap { visibility.isVisible($0.id) ? (EnginePeer($0), importer) : nil } }
                }
                func list(_ people: [(EnginePeer, PeerInvitationImportersState.Importer)]) -> Value {
                    .list(people.map { peer, importer in
                        records.namedPeer(peer, id: peer.id.toInt64(), fields: ["date": .integer(importer.date), "viaFolder": .bool(importer.joinedViaFolderLink)])
                    })
                }
                let joinedPeople = people(joined), requestedPeople = people(requested)
                var bot = false
                if case let .user(user)? = admin { bot = user.botInfo != nil }
                return LoomAppDataUpdate(["link": .string(url), "title": .optionalString(title), "revoked": .bool(isRevoked), "permanent": .bool(isPermanent),
                    "approval": .bool(requestApproval), "expiresAt": .optionalInt(expireDate), "usageLimit": .optionalInt(usageLimit),
                    "usedCount": .optionalInt(count), "pricing": pricing.map { .record(["stars": .integer($0.amount.value), "nanos": .integer($0.amount.nanos)]) } ?? .null,
                    "admin": admin.map { records.namedPeer($0, id: $0.id.toInt64(), fields: ["date": .int(Int(date)), "bot": .bool(bot)]) } ?? .null,
                    "joinedCount": .integer(joined.count), "joined": list(joinedPeople), "moreJoined": .bool(joined.canLoadMore),
                    "requestedCount": .integer(requested.count), "requested": list(requestedPeople), "moreRequested": .bool(requested.canLoadMore),
                ], native: ([admin].compactMap { $0 } + joinedPeople.map(\.0) + requestedPeople.map(\.0)).map { $0._asPeer() })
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
            let pricing = spec["stars"]?.asInt.map { StarsSubscriptionPricing(period: Self.inviteLinkSubscriptionPeriod, amount: StarsAmount(value: Int64($0), nanos: 0)) }
            let create = inviteLinkStore(id, adminId: nil).create(title: spec["title"]?.asString, expireDate: spec["expireDate"]?.asInt.map { Int32(clamping: $0) },
                usageLimit: spec["usageLimit"]?.asInt.map { Int32(clamping: $0) }, requestNeeded: spec["requestNeeded"]?.isTruthy ?? false, pricing: pricing)
            complete(call, create |> castError(Int.self) |> mapToSignal { invitation -> Signal<String, Int> in
                guard let link = invitation?.link else { return .fail(0) }
                return .single(link)
            }, value: { .string($0) })
        case .editInviteLink(_, let link, let spec):
            let edit: (LoomAppDataInviteLinkStore) -> Signal<Never, EditPeerExportedInvitationError> = { store in
                store.edit(link: link, title: spec["title"]?.asString, expireDate: spec["expireDate"]?.asInt.map { Int32(clamping: $0) },
                           usageLimit: spec["usageLimit"]?.asInt.map { Int32(clamping: $0) }, requestNeeded: spec["requestNeeded"].flatMap { $0 == .null ? nil : $0.isTruthy })
            }
            guard let (store, _) = inviteLinkStore(id, holding: link) else { return call.fail("failed") }
            complete(call, edit(store) |> map { _ in true } |> then(.single(true)) |> take(1), value: { .bool($0) })
        default: call.fail("invalid")
        }
    }

    #if DEBUG
    static let inviteLinkSubscriptionPeriod: Int32 = 300
    #else
    static let inviteLinkSubscriptionPeriod: Int32 = 2592000
    #endif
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

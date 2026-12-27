import AppAnalytics
import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

final class InvitePage: LoomAppDataHost, LoomBoundLibrary {
    private typealias Item = TelegramEngine.EngineData.Item.Peer
    #if DEBUG
    static let subscriptionPeriod: Int32 = 300
    #else
    static let subscriptionPeriod: Int32 = 2_592_000
    #endif
    private let context: any AccountContextProtocol, requests: PeerInvitationImportersContext?, hasKnownPeers: Bool
    private var lists: [String: PeerInvitationImportersContext] = [:], avatars: (any LoomPeerAvatarSource)?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        (self.context, requests, hasKnownPeers) = (context, arguments.native("manager"), arguments.native["avatarPeers"] != nil)
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("invites") { self }
        guard !hasKnownPeers else { return }
        avatars = LoomPeerAvatars.make(account: context.account, fallback: screen.images)
        screen.images = avatars
    }

    private var visibility: Signal<HiddenChatsVisibility, NoError> { HiddenChatsContext.context(for: context.account).visibility }
    private func peer(_ id: PeerId) -> Signal<EnginePeer?, NoError> { context.engine.data.subscribe(Item.Peer(id: id)) }

    private func person(_ peer: Peer, _ fields: LoomRecord = [:]) -> Value {
        avatars?.update([peer])
        let record: LoomRecord = ["id": .string("\(peer.id.toInt64())"), "avatar": .string(LoomPeerAvatars.name(peer.id))]
        return .record(record.merging(LoomPeerRecord.name(EnginePeer(peer))).merging(fields))
    }

    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let values: Signal<Value, NoError>, engine = context.engine
        switch request.fields {
        case let .inviteLink(peer): values = link(PeerId(Int64(peer.text) ?? 0)) |> map(Value.string)
        case let .joinRequests(peer, query): values = joinRequests(PeerId(Int64(peer) ?? 0), query ?? "")
        case let .inviteLinks(peer, admin): values = links(PeerId(Int64(peer) ?? 0), admin: admin.flatMap(Int64.init).map(PeerId.init))
        case let .inviteLinkDetails(peer, link):
            let context = self.context, id = PeerId(Int64(peer) ?? 0)
            values = InviteLinkStore.holding(link, context, id).map { details($0, link) } ?? (engine.data.get(Item.ExportedInvitation(id: id)) |> deliverOnMainQueue |> mapToSignal { [weak self] invitation in
                guard let self, let invitation, invitation.link == link else { return .single(.null) }
                return details((.shared(context, id), invitation), link)
            })
        default: return {}
        }
        return (values |> distinctUntilChanged |> deliverOnMainQueue).start(next: update).dispose
    }

    private func link(_ id: PeerId) -> Signal<String, NoError> {
        context.engine.data.subscribe(Item.Peer(id: id), Item.ExportedInvitation(id: id)) |> map { [prefix = context.meUrlPrefix] peer, invitation in invitation?.link ?? peer?.addressName.map { prefix + $0 } ?? "" }
    }

    private func requests(_ id: PeerId, _ query: String) -> PeerInvitationImportersContext {
        if query.isEmpty, let requests { return requests }
        if let list = lists[query] { return list }
        let list = context.engine.peers.peerInvitationImporters(peerId: id, subject: .requests(query: query.isEmpty ? nil : query))
        if query.isEmpty { list.loadMore() }
        lists = lists.filter { $0.key.isEmpty }
        lists[query] = list
        return list
    }

    private func joinRequests(_ id: PeerId, _ query: String) -> Signal<Value, NoError> {
        combineLatest(queue: .mainQueue(), peer(id), requests(id, query).state, visibility) |> map { [weak self] peer, state, visibility in
            guard let self, visibility.isVisible(id) else { return .null }
            let pending = state.importers.compactMap { importer -> Value? in
                guard importer.approvedBy == nil, let peer = importer.peer.peer, visibility.isVisible(peer.id) else { return nil }
                return self.person(peer, ["about": importer.about.map(Value.string) ?? .null, "date": .int(Int(importer.date))])
            }
            return ["query": .string(query), "hasChat": .bool(peer != nil), "broadcast": .bool(peer?._asPeer().isChannel == true), "loaded": .bool(state.hasLoadedOnce), "count": .int(Int(state.count)), "more": .bool(state.canLoadMore), "requests": .list(pending)]
        }
    }

    private func links(_ id: PeerId, admin: PeerId?) -> Signal<Value, NoError> {
        let store = InviteLinkStore.shared(context, id, admin: admin), prefix = context.meUrlPrefix
        return combineLatest(queue: .mainQueue(), store.state, peer(id), admin.map(peer) ?? .single(nil), visibility) |> mapToSignal { [weak self] state, chat, creator, visibility -> Signal<Value, NoError> in
            guard visibility.isVisible(id) else { return .single(.null) }
            guard let chat else { return .complete() }
            let permanent = admin != nil || chat.addressName == nil ? state.links.first(where: \.isPermanent) : nil
            let joined = permanent.map { store.importers(for: $0).joined.state |> map { $0.importers.prefix(3).compactMap(\.peer.peer) } } ?? .single([])
            return joined |> deliverOnMainQueue |> map { joined in
                guard let self else { return .null }
                return ["ready": true, "isAdmin": .bool(admin != nil), "isChannel": .bool(chat._asPeer().isChannel), "peer": self.person(chat._asPeer()),
                        "admin": creator.map { self.person($0._asPeer(), ["bot": .bool($0._asPeer().isBot)]) } ?? .null, "totalCount": .int(Int(state.totalCount)), "primary": permanent.map(Self.record) ?? .null,
                        "publicURL": admin == nil ? chat.addressName.map { .string(prefix + $0) } ?? .null : .null,
                        "active": state.active.hasLoadedOnce ? .list(state.links.filter { $0.link != permanent?.link }.map(Self.record)) : .null, "revoked": .list(state.revokedLinks.map(Self.record)),
                        "creators": .list(state.creators.compactMap { creator in creator.peer.peer.map { self.person($0, ["count": .int(Int(creator.count))]) } }),
                        "joined": .list(joined.map { peer in
                            self.avatars?.update([peer])
                            return ["key": .string("\(peer.id.toInt64())")]
                        }), "canLoadMore": .bool(state.active.canLoadMore || state.revoked.canLoadMore)]
            }
        }
    }

    private func details(_ found: (store: InviteLinkStore, invitation: ExportedInvitation), _ url: String) -> Signal<Value, NoError> {
        let (store, invitation) = found
        guard case let .link(_, title, isPermanent, requestApproval, isRevoked, adminId, date, _, expireDate, usageLimit, count, _, pricing) = invitation else { return .single(.null) }
        let importers = store.importers(for: invitation)
        return combineLatest(queue: .mainQueue(), peer(adminId) |> take(1), importers.joined.state, importers.requested.state, visibility) |> map { [weak self, store] admin, joined, requested, visibility in
            withExtendedLifetime(store) {}
            guard let self, visibility.isVisible(store.peerId) else { return .null }
            func people(_ state: PeerInvitationImportersState) -> Value {
                .list(state.importers.compactMap { importer in
                    importer.peer.peer.flatMap { visibility.isVisible($0.id) ? self.person($0, ["date": .int(Int(importer.date)), "viaFolder": .bool(importer.joinedViaFolderLink)]) : nil }
                })
            }
            let admin = admin.map { self.person($0._asPeer(), ["date": .int(Int(date)), "bot": .bool($0._asPeer().isBot)]) } ?? .null
            return ["link": .string(url), "title": title.map(Value.string) ?? .null, "revoked": .bool(isRevoked), "permanent": .bool(isPermanent), "approval": .bool(requestApproval), "expiresAt": Self.number(expireDate),
                    "usageLimit": Self.number(usageLimit), "usedCount": Self.number(count), "pricing": Self.price(pricing), "admin": admin, "joinedCount": .int(Int(joined.count)), "joined": people(joined),
                    "moreJoined": .bool(joined.canLoadMore), "requestedCount": .int(Int(requested.count)), "requested": people(requested), "moreRequested": .bool(requested.canLoadMore)]
        }
    }

    private static func number(_ value: Int32?) -> Value { value.map { .int(Int($0)) } ?? .null }
    private static func price(_ pricing: StarsSubscriptionPricing?) -> Value { pricing.map { ["stars": .int(Int($0.amount.value)), "nanos": .int(Int($0.amount.nanos))] } ?? .null }
    static func record(_ invitation: ExportedInvitation) -> Value {
        guard case let .link(link, title, isPermanent, requestApproval, isRevoked, _, date, startDate, expireDate, usageLimit, count, requestedCount, pricing) = invitation else { return .null }
        return ["url": .string(link), "title": title.map(Value.string) ?? .null, "permanent": .bool(isPermanent), "revoked": .bool(isRevoked), "approval": .bool(requestApproval), "paid": .bool(pricing != nil),
                "price": price(pricing), "expires": number(expireDate), "start": .int(Int(startDate ?? date)),
                "limit": number(usageLimit), "joined": number(count), "requested": number(requestedCount)]
    }

    func perform(_ request: LoomActionRequest, call _: LoomCall) {
        switch request.fields {
        case let .moreInviteLinks(peer, admin): Int64(peer).map { InviteLinkStore.shared(context, PeerId($0), admin: Int64(admin).map(PeerId.init)).loadMore() }
        case let .moreInviteImporters(peer, link, requested):
            guard let found = Int64(peer).flatMap({ InviteLinkStore.holding(link, context, PeerId($0)) }) else { return }
            let importers = found.store.importers(for: found.invitation)
            (requested ? importers.requested : importers.joined).loadMore()
        case let .moreJoinRequests(peer, query): Int64(peer).map { requests(PeerId($0), query).loadMore() }
        case let .reviewJoinRequest(peer, person, approve): if let id = Int64(peer), let person = Int64(person) { requests(PeerId(id), "").update(PeerId(person), action: approve ? .approve : .deny) }
        case let .reviewAllJoinRequests(peer, approve): Int64(peer).map { requests(PeerId($0), "").updateAll(action: approve ? .approve : .deny) }
        case let .sendInviteLink(peer, recipients):
            guard let id = Int64(peer.text) else { return }
            let recipients = recipients.compactMap { Int64($0.text).map(PeerId.init) }.filter { $0.namespace == Namespaces.Peer.CloudUser }
            _ = (link(PeerId(id)) |> take(1) |> filter { !$0.isEmpty } |> deliverOnMainQueue).start(next: { [account = context.account] link in
                let message = EnqueueMessage.message(text: link, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                recipients.forEach { _ = enqueueMessages(account: account, peerId: $0, messages: [message]).start() }
            })
        default: break
        }
    }

    func write(_ request: LoomWriteRequest, call: LoomCall) {
        let context = self.context, peers = context.engine.peers
        func id(_ peer: String) -> PeerId { PeerId(Int64(peer) ?? 0) }
        func number(_ spec: LoomRecord, _ key: String) -> Int32? { spec[key]?.asInt.map { Int32(clamping: $0) } }
        switch request.fields {
        case let .revokeInviteLink(peer, link):
            call.complete(InviteLinkStore.holding(link, context, id(peer)).map { $0.store.revoke($0.invitation) } ?? (peers.revokePeerExportedInvitation(peerId: id(peer), link: link) |> ignoreValues))
        case let .deleteInviteLink(peer, link):
            guard let found = InviteLinkStore.holding(link, context, id(peer)), found.invitation.isRevoked else { return call.fail("failed") }
            call.complete(found.store.delete(found.invitation))
        case let .deleteRevokedInviteLinks(peer, admin):
            let store = InviteLinkStore.shared(context, id(peer), admin: Int64(admin).map(PeerId.init))
            if store.current.revokedLinks.isEmpty { call.fail("failed") } else { call.complete(store.deleteRevoked()) }
        case let .createInviteLink(peer, spec):
            let pricing = spec["stars"]?.asInt.map { StarsSubscriptionPricing(period: Self.subscriptionPeriod, amount: StarsAmount(value: Int64($0), nanos: 0)) }, store = InviteLinkStore.shared(context, id(peer))
            let created = peers.createPeerExportedInvitation(peerId: id(peer), title: spec["title"]?.asString, expireDate: number(spec, "expireDate"), usageLimit: number(spec, "usageLimit"), requestNeeded: spec["requestNeeded"]?.isTruthy ?? false, subscriptionPricing: pricing)
            call.complete(created |> take(1) |> deliverOnMainQueue |> mapToSignal { invitation -> Signal<String, CreatePeerExportedInvitationError> in
                guard let invitation, let link = invitation.link else { return .fail(.generic) }
                store.add(invitation)
                return .single(link)
            }, value: Value.string)
        case let .editInviteLink(peer, link, spec):
            guard let store = InviteLinkStore.holding(link, context, id(peer))?.store else { return call.fail("failed") }
            let edited = peers.editPeerExportedInvitation(peerId: id(peer), link: link, title: spec["title"]?.asString, expireDate: number(spec, "expireDate"), usageLimit: number(spec, "usageLimit"), requestNeeded: spec["requestNeeded"].flatMap { $0 == .null ? nil : $0.isTruthy })
            call.complete(edited |> take(1) |> deliverOnMainQueue |> beforeNext { if let invitation = $0 { store.update(invitation) } }, value: { _ in true })
        case let .joinInvite(hash): join(hash, call)
        default: call.fail("unsupported")
        }
    }

    private func join(_ hash: String, _ call: LoomCall) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext())
        let held = origin.beginPresentation()
        let status: (String) -> Signal<Value, NoError> = { .single(.record(["status": .string($0)])) }
        let joined = context.engine.peers.joinChatInteractively(with: hash) |> map { result -> Value in
            switch result {
            case let .joined(peer): return .record(["status": "joined", "peer": peer.map { .string("\($0.id.toInt64())") } ?? .null])
            case let .webView(webView): return .record(["status": "webView", "webView": .record(["bot": .string("\(webView.botPeer.id.toInt64())"), "url": webView.url.map(Value.string) ?? .null,
                    "queryId": .string("\(webView.queryId)"), "peer": webView.peerId.map { .string("\($0.toInt64())") } ?? .null])])
            }
        } |> `catch` { status("\($0)") } |> then(status("empty")) |> take(1) |> deliverOnMainQueue
        call.waiveTimeout()
        call.onCancel(joined.start(next: { value in
            withExtendedLifetime((held, origin.beginPresentation())) { call.reply(value) }
        }).dispose)
    }
}

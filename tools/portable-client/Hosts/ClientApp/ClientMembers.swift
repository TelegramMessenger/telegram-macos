import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientMembers {
    private let account: PeerId
    private let postbox: Postbox
    private let peers: ClientPeers
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let changed: () -> Void
    private let failed: (ClientFailure) -> Void
    private var peer: Peer?
    private var link: String?
    private var list = ClientMemberPage()
    private var loadMore: (() -> Void)?
    private var known: [PeerId: Peer] = [:]
    private var presences: [PeerId: TelegramUserPresence] = [:]
    private var watched: Set<PeerId> = []
    private var busy: Set<PeerId> = []
    private var isAdding = false
    private let paging = MetaDisposable()
    private let watching = MetaDisposable()

    init(_ postbox: Postbox, account: PeerId, peers: ClientPeers, labels: ClientLabels, avatars: ClientAvatars, changed: @escaping () -> Void, failed: @escaping (ClientFailure) -> Void) {
        (self.postbox, self.account, self.peers, self.labels, self.avatars, self.changed, self.failed) = (postbox, account, peers, labels, avatars, changed, failed)
    }

    deinit {
        [paging, watching].forEach { $0.dispose() }
    }

    private var rights: ClientRights { ClientRights(peer, account: account) }

    var ids: [PeerId] { list.members.map(\.id) }

    var invitation: String { rights.sharesLink ? link ?? "" : "" }

    var isShown: Bool { rights.listsMembers && (list.members.isEmpty ? list.isLoading : list.members.contains { known[$0.id] != nil }) }

    func update(_ view: PeerView) {
        peer = peerViewMainPeer(view)
        let invitation = (view.cachedData as? CachedGroupData)?.exportedInvitation ?? (view.cachedData as? CachedChannelData)?.exportedInvitation
        link = invitation?.link ?? peer?.addressName.map { "https://t.me/" + $0 }
        if peer is TelegramGroup {
            list = ClientMemberPage(members: ((view.cachedData as? CachedGroupData)?.participants?.participants ?? []).map { ClientMember($0) }, isLoading: false)
            watch()
        } else if loadMore == nil {
            more()
        }
        changed()
    }

    func more() {
        guard rights.listsMembers, let channel = peer as? TelegramChannel else { return }
        if let loadMore { return loadMore() }
        loadMore = {}
        let (watching, more) = peers.members(channel.id) { [weak self] page in
            self?.list = page
            self?.watch()
            self?.changed()
        }
        paging.set(watching)
        loadMore = more
    }

    private func watch() {
        let ids = Set(self.ids)
        guard ids != watched else { return }
        watched = ids
        watching.set((postbox.multiplePeersView(Array(ids)) |> deliverOnMainQueue).start(next: { [weak self] view in
            self?.known = view.peers
            self?.presences = view.presences.compactMapValues { $0 as? TelegramUserPresence }
            self?.changed()
        }))
    }

    func add(_ person: PeerId) {
        guard let peer, rights.addsMembers, !isAdding else { return }
        isAdding = true
        changed()
        run(peers.add(person, to: peer)) { $0.isAdding = false }
    }

    private func run(_ request: Signal<Void, ClientFailure>, _ finish: @escaping (ClientMembers) -> Void) {
        let ended = { [weak self] (error: ClientFailure?) in
            guard let self else { return }
            finish(self)
            changed()
            if let error { failed(error) }
        }
        let _ = (request |> deliverOnMainQueue).start(error: ended, completed: { ended(nil) })
    }

    func change(_ action: ClientMemberAction, _ id: PeerId) {
        guard let peer, let member = list.members.first(where: { $0.id == id }), rights.actions(on: member).contains(action), busy.insert(id).inserted else { return }
        changed()
        run(peers.change(action, id, in: peer, rights: rights.promotion)) { $0.busy.remove(id) }
    }

    var management: Value {
        let rights = rights
        return ["add": .bool(rights.addsMembers), "adding": .bool(isAdding), "link": .string(invitation), "more": .bool(list.hasMore), "loading": .bool(list.isLoading),
                "rights": .list(ClientRights.names.filter { rights.promotion.contains($0.right) }.map { .string($0.name) })]
    }

    var rows: [Value] {
        let rights = rights, now = Int32(Date().timeIntervalSince1970)
        return list.members.compactMap { member in
            guard let peer = known[member.id] else { return nil }
            let presence = presences[member.id], bot = (peer as? TelegramUser)?.botInfo != nil
            var kind: Value = .null, until: Value = .null, online = member.id == account
            switch presence?.status {
            case let .present(time)?: (kind, until, online) = ("present", .int(Int(time)), online || time > now)
            case .recently?: kind = "recently"
            case .lastWeek?: kind = "lastWeek"
            case .lastMonth?: kind = "lastMonth"
            case .none?: kind = "none"
            case nil: break
            }
            return ["id": .string(String(member.id.toInt64())), "title": .string(labels.person(peer)), "avatar": .string(avatars.name(peer)), "role": .string(member.roleName), "rank": member.rank.map { .string($0) } ?? .null,
                    "status": .string(bot ? labels.text("Presence.bot") : member.id == account ? labels.text("Peer.Status.online") : labels.presence(presence)), "online": .bool(online), "presence": kind, "until": until,
                    "joinedAt": member.joined.map { .int(Int($0)) } ?? .null, "peerNumber": .int(Int(member.id.id._internalGetInt64Value())), "busy": .bool(busy.contains(member.id)),
                    "actions": .list(rights.actions(on: member).map { .string($0.rawValue) })]
        }
    }
}

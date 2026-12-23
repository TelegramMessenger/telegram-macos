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
    private var list = ClientMemberList()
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
        paging.dispose()
        watching.dispose()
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
            list.replace(((view.cachedData as? CachedGroupData)?.participants?.participants ?? []).map { ClientMember($0) })
            watch()
        } else if list.members.isEmpty {
            more()
        }
        changed()
    }

    func more() {
        guard rights.listsMembers, let channel = peer as? TelegramChannel, let request = list.next() else { return }
        paging.set((peers.members(channel.id, after: request.offset) |> deliverOnMainQueue).start(next: { [weak self] page in
            self?.list.receive(page, for: request)
            self?.watch()
            self?.changed()
        }))
        changed()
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
        let _ = (peers.add(person, to: peer) |> deliverOnMainQueue).start(next: { [weak self] member in
            if let member { self?.list.add(member) }
            self?.watch()
        }, error: { [weak self] error in
            self?.isAdding = false
            self?.changed()
            self?.failed(error)
        }, completed: { [weak self] in
            self?.isAdding = false
            self?.changed()
        })
    }

    func change(_ action: ClientMemberAction, _ id: PeerId) {
        guard let peer, let member = list.members.first(where: { $0.id == id }), rights.actions(on: member).contains(action), busy.insert(id).inserted else { return }
        changed()
        let _ = (peers.change(action, id, in: peer, rights: rights.promotion) |> deliverOnMainQueue).start(next: { [weak self] member in
            if let member { self?.list.update(member) }
        }, error: { [weak self] error in
            self?.busy.remove(id)
            self?.changed()
            self?.failed(error)
        }, completed: { [weak self] in
            self?.busy.remove(id)
            if action == .remove { self?.list.remove(id) }
            self?.changed()
        })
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

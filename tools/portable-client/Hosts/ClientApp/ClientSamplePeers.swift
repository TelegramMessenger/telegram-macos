import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSamplePeers: ClientPeers {
    private let postbox: Postbox
    private let own: PeerId
    private let labels: ClientLabels
    private let refusing = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(6))
    private var rosters: [PeerId: [ChannelParticipant]]

    init(_ postbox: Postbox, own: PeerId, labels: ClientLabels) {
        (self.postbox, self.own, self.labels, rosters) = (postbox, own, labels, ClientSampleChannels.rosters(own))
    }

    private static func member(_ id: PeerId, admin: ChannelParticipantAdminInfo? = nil) -> ChannelParticipant {
        .member(id: id, invitedAt: Int32(Date().timeIntervalSince1970), adminInfo: admin, banInfo: nil, rank: nil, subscriptionUntilDate: nil)
    }

    private func answer<T, E>(_ work: @escaping () -> Signal<T, E>) -> Signal<T, E> {
        Signal<Void, E>.single(()) |> delay(0.3, queue: .mainQueue()) |> mapToSignal { work() }
    }

    func search(_ text: String) -> Signal<[Peer], NoError> { .single(ClientSampleChannels.flyers.filter { labels.person($0).lowercased().hasPrefix(text) }) }

    func members(_ id: PeerId, after offset: Int) -> Signal<[ClientMember]?, NoError> {
        answer { [self] in .single((rosters[id] ?? []).dropFirst(offset).prefix(ClientMemberList.page).map { ClientMember($0) }) }
    }

    func add(_ person: PeerId, to peer: Peer) -> Signal<ClientMember?, ClientFailure> {
        answer { [self] in
            guard person != refusing else { return .fail(.restricted(person)) }
            if peer is TelegramGroup { return group(peer.id) { $0 + [.member(id: person, invitedBy: self.own, invitedAt: 0, rank: nil)] } |> map { _ in nil } |> castError(ClientFailure.self) }
            let member = Self.member(person)
            return roster(peer.id) { [member] + $0 } |> map { _ in ClientMember(member) } |> castError(ClientFailure.self)
        }
    }

    func change(_ action: ClientMemberAction, _ person: PeerId, in peer: Peer, rights: TelegramChatAdminRightsFlags) -> Signal<ClientMember?, ClientFailure> {
        answer { [self] in
            if peer is TelegramGroup {
                return group(peer.id) { members in
                    members.compactMap { member in
                        guard member.peerId == person else { return member }
                        switch action {
                        case .promote: return .admin(id: person, invitedBy: self.own, invitedAt: 0, rank: nil)
                        case .demote: return .member(id: person, invitedBy: self.own, invitedAt: 0, rank: nil)
                        case .remove: return nil
                        }
                    }
                } |> map { _ in nil } |> castError(ClientFailure.self)
            }
            let admin = action == .promote ? ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: rights), promotedBy: own, canBeEditedByAccountPeer: true) : nil
            let changed = action == .remove ? nil : Self.member(person, admin: admin)
            return roster(peer.id) { $0.compactMap { $0.peerId == person ? changed : $0 } } |> map { _ in changed.map { ClientMember($0) } } |> castError(ClientFailure.self)
        }
    }

    private func roster(_ id: PeerId, _ change: ([ChannelParticipant]) -> [ChannelParticipant]) -> Signal<Void, NoError> {
        let members = change(rosters[id] ?? [])
        rosters[id] = members
        return postbox.transaction { transaction in
            transaction.updatePeerCachedData(peerIds: [id]) { _, data in
                guard let data = data as? CachedChannelData else { return data }
                return data.withUpdatedParticipantsSummary(data.participantsSummary.withUpdatedMemberCount(Int32(members.count)))
            }
        } |> deliverOnMainQueue
    }

    private func group(_ id: PeerId, _ change: @escaping ([GroupParticipant]) -> [GroupParticipant]) -> Signal<Void, NoError> {
        postbox.transaction { transaction in
            guard let group = transaction.getPeer(id) as? TelegramGroup, let data = transaction.getPeerCachedData(peerId: id) as? CachedGroupData, let old = data.participants else { return }
            let members = change(old.participants)
            transaction.updatePeersInternal([group.updateParticipantCount(members.count)]) { $1 }
            transaction.updatePeerCachedData(peerIds: [id]) { _, _ in data.withUpdatedParticipants(CachedGroupParticipants(participants: members, version: old.version + 1)) }
        } |> deliverOnMainQueue
    }
}

import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientMemberPage {
    var members: [ClientMember] = [], hasMore = false, isLoading = true
}

protocol ClientPeers: AnyObject {
    func search(_ text: String) -> Signal<[Peer], NoError>
    func members(_ id: PeerId, _ updated: @escaping (ClientMemberPage) -> Void) -> (watching: Disposable, more: () -> Void)
    func add(_ person: PeerId, to peer: Peer) -> Signal<Void, ClientFailure>
    func change(_ action: ClientMemberAction, _ person: PeerId, in peer: Peer, rights: TelegramChatAdminRightsFlags) -> Signal<Void, ClientFailure>
}

final class ClientEnginePeers: ClientPeers {
    private let engine: TelegramEngine
    private let peers: TelegramEngine.Peers
    private let manager: PeerChannelMemberCategoriesContextsManager

    init(_ engine: TelegramEngine, _ manager: PeerChannelMemberCategoriesContextsManager) { (self.engine, peers, self.manager) = (engine, engine.peers, manager) }

    private static func isGroup(_ peer: Peer) -> Bool { if case .broadcast? = (peer as? TelegramChannel)?.info { false } else { true } }

    func search(_ text: String) -> Signal<[Peer], NoError> { engine.contacts.searchRemotePeers(query: text) |> map { ($0 + $1).map { $0.peer._asPeer() } } }

    func members(_ id: PeerId, _ updated: @escaping (ClientMemberPage) -> Void) -> (watching: Disposable, more: () -> Void) {
        let (watching, control) = manager.recent(peerId: id) { state in
            let isLoading = if case .loading = state.loadingState { true } else { false }
            updated(ClientMemberPage(members: state.list.map { ClientMember($0.participant) }, hasMore: state.loadingState != .ready(hasMore: false), isLoading: isLoading))
        }
        return (watching, { [manager] in manager.loadMore(peerId: id, control: control) })
    }

    func add(_ person: PeerId, to peer: Peer) -> Signal<Void, ClientFailure> {
        guard peer is TelegramChannel else { return peers.addGroupMember(peerId: peer.id, memberId: person) |> mapError { ClientFailure($0, person) } }
        let group = Self.isGroup(peer)
        return manager.addMembers(peerId: peer.id, memberIds: [person]) |> map { _ in } |> mapError { ClientFailure($0, person, group: group) }
    }

    func change(_ action: ClientMemberAction, _ person: PeerId, in peer: Peer, rights: TelegramChatAdminRightsFlags) -> Signal<Void, ClientFailure> {
        let unknown = ClientFailure.text("UnknownError"), group = Self.isGroup(peer), basic = peer is TelegramGroup
        switch action {
        case .promote where basic: return peers.addGroupAdmin(peerId: peer.id, adminId: person) |> mapError { ClientFailure($0) }
        case .demote where basic: return peers.removeGroupAdmin(peerId: peer.id, adminId: person) |> mapError { _ in unknown }
        case .remove where basic: return peers.removePeerMember(peerId: peer.id, memberId: person) |> mapError { _ in unknown }
        case .promote: return manager.updateMemberAdminRights(peerId: peer.id, memberId: person, adminRights: TelegramChatAdminRights(rights: rights), rank: nil) |> map { _ in } |> mapError { ClientFailure($0, group: group) }
        case .demote: return manager.updateMemberAdminRights(peerId: peer.id, memberId: person, adminRights: nil, rank: nil) |> map { _ in } |> mapError { _ in unknown }
        case .remove:
            return peers.removeChannelMember(peerId: peer.id, memberId: person, rights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max)) |> deliverOnMainQueue |> beforeNext { [manager] in
                if let removed = $0.1 { manager.externallyAdded(peerId: peer.id, participant: removed) }
            } |> map { _ in } |> mapError { _ in unknown }
        }
    }
}

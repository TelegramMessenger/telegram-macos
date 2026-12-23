import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

protocol ClientPeers: AnyObject {
    func search(_ text: String) -> Signal<[Peer], NoError>
    func members(_ id: PeerId, after offset: Int) -> Signal<[ClientMember]?, NoError>
    func add(_ person: PeerId, to peer: Peer) -> Signal<ClientMember?, ClientFailure>
    func change(_ action: ClientMemberAction, _ person: PeerId, in peer: Peer, rights: TelegramChatAdminRightsFlags) -> Signal<ClientMember?, ClientFailure>
}

final class ClientEnginePeers: ClientPeers {
    private let engine: TelegramEngine
    private let peers: TelegramEngine.Peers

    init(_ engine: TelegramEngine) { (self.engine, peers) = (engine, engine.peers) }

    private static func isGroup(_ peer: Peer) -> Bool {
        if case .broadcast? = (peer as? TelegramChannel)?.info { return false }
        return true
    }

    func search(_ text: String) -> Signal<[Peer], NoError> { engine.contacts.searchRemotePeers(query: text) |> map { ($0 + $1).map { $0.peer._asPeer() } } }

    func members(_ id: PeerId, after offset: Int) -> Signal<[ClientMember]?, NoError> {
        peers.channelMembers(peerId: id, category: .recent(.all), offset: Int32(clamping: offset), limit: Int32(ClientMemberList.page)) |> map { $0?.map { ClientMember($0.participant) } }
    }

    func add(_ person: PeerId, to peer: Peer) -> Signal<ClientMember?, ClientFailure> {
        guard peer is TelegramChannel else { return peers.addGroupMember(peerId: peer.id, memberId: person) |> map { _ in nil } |> mapError { ClientFailure($0, person) } }
        let group = Self.isGroup(peer)
        return peers.addChannelMember(peerId: peer.id, memberId: person) |> map { ClientMember($0.1.participant) } |> mapError { ClientFailure($0, person, group: group) }
    }

    func change(_ action: ClientMemberAction, _ person: PeerId, in peer: Peer, rights: TelegramChatAdminRightsFlags) -> Signal<ClientMember?, ClientFailure> {
        let unknown = ClientFailure.text("UnknownError"), group = Self.isGroup(peer), basic = peer is TelegramGroup
        switch action {
        case .promote where basic: return peers.addGroupAdmin(peerId: peer.id, adminId: person) |> map { _ in nil } |> mapError { ClientFailure($0) }
        case .demote where basic: return peers.removeGroupAdmin(peerId: peer.id, adminId: person) |> map { _ in nil } |> mapError { _ in unknown }
        case .remove where basic: return peers.removePeerMember(peerId: peer.id, memberId: person) |> map { _ in nil } |> mapError { _ in unknown }
        case .promote:
            return peers.updateChannelAdminRights(peerId: peer.id, adminId: person, rights: TelegramChatAdminRights(rights: rights), rank: nil) |> map { ClientMember($0.1.participant) } |> mapError { ClientFailure($0, group: group) }
        case .demote: return peers.updateChannelAdminRights(peerId: peer.id, adminId: person, rights: nil, rank: nil) |> map { ClientMember($0.1.participant) } |> mapError { _ in unknown }
        case .remove: return peers.removeChannelMember(peerId: peer.id, memberId: person, rights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max)) |> map { _ in nil } |> mapError { _ in unknown }
        }
    }
}

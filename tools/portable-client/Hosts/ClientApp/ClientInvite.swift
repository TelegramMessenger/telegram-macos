import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientInvite {
    let state: [String: Value]
    let people: [Peer]
    let asks: Bool
}

enum ClientInvitation {
    case chat(PeerId)
    case expired
    case paid
    case sheet(ClientInvite)

    init(_ state: ExternalJoiningChatState) {
        switch state {
        case let .alreadyJoined(peer), let .peek(peer, _): self = .chat(peer.id)
        case .invalidHash: self = .expired
        case let .invite(invite) where invite.subscriptionPricing != nil: self = .paid
        case let .invite(invite): self = .sheet(ClientInvite(state: InviteJoinScreens.state(invite), people: InviteJoinScreens.native(invite)["avatarPeers"] as? [Peer] ?? [], asks: invite.flags.requestNeeded))
        }
    }
}

protocol ClientJoining: AnyObject {
    func invitation(_ hash: String) -> Signal<ClientInvitation, JoinLinkInfoError>
    func join(_ hash: String, _ call: LoomCall)
}

final class ClientEngineJoining: ClientJoining {
    private let backend: LoomAppDataAccountBackend

    init(_ backend: LoomAppDataAccountBackend) { self.backend = backend }

    func invitation(_ hash: String) -> Signal<ClientInvitation, JoinLinkInfoError> { backend.engine.peers.joinLinkInformation(hash) |> map(ClientInvitation.init) }

    func join(_ hash: String, _ call: LoomCall) { backend.joinInvite(hash, call) }
}

extension LoomAppDataAccountHooks {
    var analytics: (LoomCall) -> () -> AnyObject? { { _ in { nil } } }
}

enum LoomPeerAvatars {
    static func name(_ id: PeerId) -> String { "peer:\(id.toInt64())" }
}

struct ClientPeerColor {
    let loomSRGBHex: String
}

struct ClientPeerColors {
    func peerColors(_ index: Int) -> (top: ClientPeerColor, bottom: ClientPeerColor) {
        let names = ClientAvatars.colors(index)
        return (ClientPeerColor(loomSRGBHex: names.top), ClientPeerColor(loomSRGBHex: names.bottom))
    }
}

struct ClientInviteTheme {
    let colors = ClientPeerColors()
}

let theme = ClientInviteTheme()

class TelegramFilterCategory {
    let category: ChatListFilterPeerCategories

    init(category: ChatListFilterPeerCategories) { self.category = category }
}

class TelegramStoryRepostPeerObject {}

extension Peer {
    var rawDisplayTitle: String { loomPeerDisplayName(self) }
}

import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientAccess {
    var forwarding: Bool?
    var joinToSend: Bool?
    var approve: Bool?
}

protocol ClientProfiles: AnyObject {
    func check(_ name: String, _ domain: AddressNameDomain) -> Signal<AddressNameValidationStatus, NoError>
    func setName(_ name: String?, _ domain: AddressNameDomain) -> Signal<Never, ClientFailure>
    func setActive(_ name: String, _ active: Bool, _ domain: AddressNameDomain) -> Signal<Never, ClientFailure>
    func reorder(_ names: [TelegramPeerUsername], _ domain: AddressNameDomain) -> Signal<Never, ClientFailure>
    func setProfile(first: String?, last: String?, about: String?) -> Signal<Never, ClientFailure>
    func removeBirthday() -> Signal<Never, ClientFailure>
    func setInfo(_ id: PeerId, title: String?, about: String?) -> Signal<Never, ClientFailure>
    func setAccess(_ id: PeerId, _ access: ClientAccess) -> Signal<Never, ClientFailure>
    func revokeLink(_ id: PeerId) -> Signal<Never, ClientFailure>
    func published() -> Signal<[Peer], NoError>
}

final class ClientEngineProfiles: ClientProfiles {
    private let engine: TelegramEngine

    init(_ engine: TelegramEngine) { self.engine = engine }

    private func done<T, E>(_ signal: Signal<T, E>) -> Signal<Never, ClientFailure> { signal |> mapError { _ in .text("UnknownError") } |> ignoreValues }

    func check(_ name: String, _ domain: AddressNameDomain) -> Signal<AddressNameValidationStatus, NoError> { engine.peers.validateAddressNameInteractive(domain: domain, name: name) }

    func setName(_ name: String?, _ domain: AddressNameDomain) -> Signal<Never, ClientFailure> { done(engine.peers.updateAddressName(domain: domain, name: name)) }

    func setActive(_ name: String, _ active: Bool, _ domain: AddressNameDomain) -> Signal<Never, ClientFailure> { done(engine.peers.toggleAddressNameActive(domain: domain, name: name, active: active)) }

    func reorder(_ names: [TelegramPeerUsername], _ domain: AddressNameDomain) -> Signal<Never, ClientFailure> { done(engine.peers.reorderAddressNames(domain: domain, names: names)) }

    func setProfile(first: String?, last: String?, about: String?) -> Signal<Never, ClientFailure> { done(engine.accountData.updateProfile(firstName: first, lastName: last, about: about)) }

    func removeBirthday() -> Signal<Never, ClientFailure> { done(engine.accountData.updateBirthday(birthday: nil)) }

    func setInfo(_ id: PeerId, title: String?, about: String?) -> Signal<Never, ClientFailure> {
        let titled = title.map { done(engine.peers.updatePeerTitle(peerId: id, title: $0)) } ?? .complete()
        return titled |> then(about.map { done(engine.peers.updatePeerDescription(peerId: id, description: $0.isEmpty ? nil : $0)) } ?? .complete())
    }

    func setAccess(_ id: PeerId, _ access: ClientAccess) -> Signal<Never, ClientFailure> {
        var all = Signal<Never, ClientFailure>.complete()
        if let forwarding = access.forwarding { all = all |> then(done(engine.peers.toggleMessageCopyProtection(peerId: id, enabled: !forwarding))) }
        if let joinToSend = access.joinToSend { all = all |> then(done(engine.peers.toggleChannelJoinToSend(peerId: id, enabled: joinToSend))) }
        if let approve = access.approve { all = all |> then(done(engine.peers.toggleChannelJoinRequest(peerId: id, enabled: approve))) }
        return all
    }

    func revokeLink(_ id: PeerId) -> Signal<Never, ClientFailure> { done(engine.peers.revokePersistentPeerExportedInvitation(peerId: id)) }

    func published() -> Signal<[Peer], NoError> { engine.peers.adminedPublicChannels() |> map { $0.map { $0.peer._asPeer() } } }
}

import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSampleProfiles: ClientProfiles {
    private static let taken: Set<String> = ["mira", "alexsample", "cloud_diary_sample"], sold: Set<String> = ["sample"]

    private let account: Account
    private let engine: TelegramEngine

    init(_ account: Account, _ engine: TelegramEngine) { (self.account, self.engine) = (account, engine) }

    static func visibility(_ account: Account, _ id: PeerId) -> Signal<Value, NoError> {
        account.viewTracker.peerView(id) |> map { view in
            guard let channel = peerViewMainPeer(view) as? TelegramChannel else { return ["ready": .bool(peerViewMainPeer(view) != nil), "kind": "none", "usernames": [], "joined": []] }
            let link = (view.cachedData as? CachedChannelData)?.exportedInvitation?.link, name = channel.addressName.map { Value.string($0) } ?? .null, isChannel = if case .broadcast = channel.info { true } else { false }
            return ["ready": true, "kind": .string(isChannel ? "broadcast" : "supergroup"), "addressName": name, "prefix": "https://t.me/", "displayPrefix": "t.me/", "link": link.map { ["url": .string($0), "joined": 0] } ?? .null, "joined": [],
                    "admined": [], "adminedCount": 0, "isPremium": false, "premiumIsBlocked": true, "freeLimit": 10, "premiumLimit": 20, "discussion": false,
                    "usernames": .list(channel.usernames.map { ["username": .string($0.username), "active": .bool($0.isActive), "editable": .bool($0.flags.contains(.isEditable))] }),
                    "joinToSend": .bool(channel.flags.contains(.joinToSend)), "requestToJoin": .bool(channel.flags.contains(.requestToJoin)), "copyProtected": .bool(channel.flags.contains(.copyProtectionEnabled))]
        }
    }

    private func edit(_ change: @escaping (Transaction) -> Void) -> Signal<Never, ClientFailure> {
        account.postbox.transaction { change($0) } |> delay(0.3, queue: .mainQueue()) |> castError(ClientFailure.self) |> ignoreValues
    }

    private func edit(_ id: PeerId, _ change: @escaping (TelegramChannel) -> TelegramChannel) -> Signal<Never, ClientFailure> {
        edit { transaction in if let channel = transaction.getPeer(id) as? TelegramChannel { transaction.updatePeersInternal([change(channel)]) { $1 } } }
    }

    func check(_ name: String, _ domain: AddressNameDomain) -> Signal<AddressNameValidationStatus, NoError> {
        engine.peers.validateAddressNameInteractive(domain: domain, name: name) |> take(1) |> mapToSignal { status in
            guard case .checking = status else { return .single(status) }
            let answer: AddressNameAvailability = Self.taken.contains(name.lowercased()) ? .taken : Self.sold.contains(name.lowercased()) ? .purchaseAvailable : .available
            return .single(.checking) |> then(.single(.availability(answer)) |> delay(0.3, queue: .mainQueue()))
        }
    }

    func setName(_ name: String?, _ domain: AddressNameDomain) -> Signal<Never, ClientFailure> {
        if case let .peer(id) = domain { return edit(id) { $0.withUpdatedAddressName(name) } }
        let own = account.peerId
        return edit { transaction in if let user = transaction.getPeer(own) as? TelegramUser { transaction.updatePeersInternal([user.withUpdatedUsername(name)]) { $1 } } }
    }

    func setProfile(first: String?, last: String?, about: String?) -> Signal<Never, ClientFailure> {
        let own = account.peerId
        return edit { transaction in
            if let user = transaction.getPeer(own) as? TelegramUser { transaction.updatePeersInternal([user.withUpdatedNames(firstName: first ?? user.firstName, lastName: last ?? user.lastName)]) { $1 } }
            if let about { transaction.updatePeerCachedData(peerIds: [own]) { ($1 as? CachedUserData ?? CachedUserData()).withUpdatedAbout(about) } }
        }
    }

    func setBirthday(_ birthday: TelegramBirthday?) -> Signal<Never, ClientFailure> {
        let own = account.peerId
        return edit { $0.updatePeerCachedData(peerIds: [own]) { ($1 as? CachedUserData ?? CachedUserData()).withUpdatedBirthday(birthday) } }
    }

    func setInfo(_ id: PeerId, title: String?, about: String?) -> Signal<Never, ClientFailure> {
        edit { transaction in
            if let title, let peer = transaction.getPeer(id).flatMap({ ClientSampleChannels.renamed($0, title) }) { transaction.updatePeersInternal([peer]) { $1 } }
            guard let about else { return }
            transaction.updatePeerCachedData(peerIds: [id]) { ($1 as? CachedChannelData)?.withUpdatedAbout(about) ?? ($1 as? CachedGroupData)?.withUpdatedAbout(about) ?? $1 }
        }
    }

    func setAccess(_ id: PeerId, _ access: ClientAccess) -> Signal<Never, ClientFailure> {
        edit(id) { channel in
            var flags = channel.flags
            for (flag, on) in [(.copyProtectionEnabled, access.forwarding.map { !$0 }), (.joinToSend, access.joinToSend), (.requestToJoin, access.approve)] as [(TelegramChannelFlags, Bool?)] {
                if let on { on ? flags.formUnion(flag) : flags.subtract(flag) }
            }
            return channel.withUpdatedFlags(flags)
        }
    }

    func revokeLink(_ id: PeerId) -> Signal<Never, ClientFailure> {
        edit { transaction in transaction.updatePeerCachedData(peerIds: [id]) { ($1 as? CachedChannelData)?.withUpdatedExportedInvitation(ClientSampleChannels.invitation("new-" + String(Int32.random(in: 1000 ... 9999)))) ?? $1 } }
    }
}

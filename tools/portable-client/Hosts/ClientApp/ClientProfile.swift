import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientProfile {
    private weak var screen: Screen?
    private let watching = DisposableSet()
    private var members: [Value] = []
    private var shared: ClientShared?
    private var picked: String?

    init(_ screen: Screen, _ id: PeerId, engine: TelegramEngine, account: Account, labels: ClientLabels, avatars: ClientAvatars) {
        self.screen = screen
        if id != account.peerId {
            shared = ClientShared(id, account: account, labels: labels, pictures: avatars.pictures) { [weak self] in self?.present() }
            screen.draw { [weak self, weak screen] name, canvas, rect in self?.shared?.draw(name, canvas, rect) == true || avatars.draw(name, canvas, rect, on: screen) }
        }
        let view = account.viewTracker.peerView(id, updateData: true) |> deliverOnMainQueue
        watching.add(view.start(next: { [weak screen] view in
            guard let peer = peerViewMainPeer(view) else { return }
            screen?.show(["person": Self.facts(view, peer, account: account.peerId, labels: labels, avatars: avatars)])
        }))
        let roles: Signal<[(PeerId, String)], NoError> = id.namespace == Namespaces.Peer.CloudChannel
            ? engine.peers.channelMembers(peerId: id) |> map { members in (members ?? []).map { ($0.participant.peerId, Self.role($0.participant)) } }
            : account.postbox.peerView(id: id) |> map { view in ((view.cachedData as? CachedGroupData)?.participants?.participants ?? []).map { ($0.peerId, Self.role($0)) } }
        let members = roles |> mapToSignal { roles in combineLatest(roles.map { item in account.postbox.peerView(id: item.0) |> map { ($0, item.1) } }) } |> deliverOnMainQueue
        watching.add(members.start(next: { [weak self] members in
            self?.members = members.compactMap { view, role -> Value? in
                guard let peer = peerViewMainPeer(view) else { return nil }
                return ["id": .string(String(peer.id.toInt64())), "title": .string(labels.person(peer)), "avatar": .string(avatars.name(peer)), "role": .string(role),
                        "status": .string(labels.presence(view, peer)), "statusColor": .string(labels.isOnline(view) || peer.id == account.peerId ? "accent" : "secondary")]
            }
            self?.present()
        }))
    }

    deinit { watching.dispose() }

    private var tabs: [String] { (members.isEmpty ? [] : ["members"]) + (shared?.kinds ?? []) }

    private var tab: String? { picked.flatMap { tabs.contains($0) ? $0 : nil } ?? tabs.first }

    private func present() {
        if let tab { shared?.open(tab) }
        screen?.show(["tabs": .list(tabs.map { .string($0) }), "tab": .string(tab ?? ""), "members": .list(members), "shared": tab.flatMap { shared?.value($0) } ?? .null])
    }

    func handle(_ name: String, _ value: String, on pages: ClientPages) -> Bool {
        switch name {
        case "more": if let tab { shared?.more(tab) }
        case "tab":
            picked = value
            present()
        case "message": if let message = ClientSharedRow.id(value) { pages.reveal(message) }
        default: return false
        }
        return true
    }

    private static func role(_ participant: ChannelParticipant) -> String {
        switch participant {
        case .creator: return "owner"
        case let .member(_, _, admin, _, _, _): return admin == nil ? "member" : "admin"
        }
    }

    private static func role(_ participant: GroupParticipant) -> String {
        switch participant {
        case .creator: return "owner"
        case .admin: return "admin"
        case .member: return "member"
        }
    }

    private static func facts(_ view: PeerView, _ peer: Peer, account: PeerId, labels: ClientLabels, avatars: ClientAvatars) -> Value {
        let user = peer as? TelegramUser, channel = peer as? TelegramChannel, data = view.cachedData
        let about = (data as? CachedUserData)?.about ?? (data as? CachedGroupData)?.about ?? (data as? CachedChannelData)?.about
        let member = channel.map { $0.participationStatus == .member } ?? (peer as? TelegramGroup).map { $0.membership == .Member } ?? true
        return [
            "title": .string(labels.person(peer)), "avatar": .string(avatars.name(peer)), "status": .string(labels.status(view)), "online": .bool(labels.isOnline(view)), "me": .bool(peer.id == account),
            "kind": .string(labels.kind(peer)), "bot": .bool(user?.botInfo != nil), "phone": user?.phone.map { .string($0) } ?? .null, "username": peer.addressName.map { .string($0) } ?? .null, "about": about.map { .string($0) } ?? .null,
            "birthday": (data as? CachedUserData)?.birthday.map { .string(labels.birthday($0)) } ?? .null, "blocked": .bool((data as? CachedUserData)?.isBlocked == true), "member": .bool(member),
            "muted": .bool((view.notificationSettings as? TelegramPeerNotificationSettings)?.isMuted == true),
        ]
    }
}

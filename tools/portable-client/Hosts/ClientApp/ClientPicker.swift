import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientPicker {
    struct Request {
        var title: String
        var kinds: Set<String>
        var excluded: Set<PeerId> = []
    }

    private static let recent = 100
    let state: [String: Value] = ["initData": ["ready": true, "selected": [], "limit": 1, "okTitle": "", "preventsConcurrent": false, "isNewGroup": false, "maxGroupMembers": 0, "maxSupergroupMembers": 0]]
    private(set) var peers: [PeerId: Peer] = [:]
    private let request: Request
    private let account: Account
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let query = ValuePromise("", ignoreRepeated: true)
    private let finding = MetaDisposable()

    init(_ request: Request, account: Account, labels: ClientLabels, avatars: ClientAvatars) {
        (self.request, self.account, self.labels, self.avatars) = (request, account, labels, avatars)
    }

    deinit { finding.dispose() }

    static func offered(_ peers: [Peer], _ request: Request, own: PeerId) -> [Peer] {
        var seen: Set<PeerId> = [own]
        return peers.filter { peer in
            guard !request.excluded.contains(peer.id), !peer.isDeleted, seen.insert(peer.id).inserted else { return false }
            if let user = peer as? TelegramUser { return request.kinds.contains(user.botInfo == nil ? "contacts" : "bots") }
            guard let channel = peer as? TelegramChannel else { return peer is TelegramGroup && request.kinds.contains("groups") }
            if case .broadcast = channel.info { return request.kinds.contains("channels") }
            return !channel.isMonoForum && request.kinds.contains("groups")
        }
    }

    func install(_ libraries: LoomLibraries) {
        libraries.implementAsync("peers.cache") { _, call in call.reply() }
        libraries.implementAsync("ui.request") { [self] arguments, call in
            let command = arguments.first?.asList ?? []
            switch command.first?.asString {
            case "search": query.set(command.last?.asString ?? "")
            case "confirm" where command.count == 3: call.send(command[1].asString ?? "", [true, command[2]])
            default: break
            }
            call.reply()
        }
    }

    func start(_ screen: Screen) {
        let account = account
        let found = query.get() |> mapToSignal { text -> Signal<[Peer], NoError> in
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard text.isEmpty else { return account.postbox.searchPeers(query: text) |> map { $0.compactMap(\.chatMainPeer) } }
            return account.viewTracker.tailChatListView(groupId: .root, count: Self.recent) |> map { view, _ in
                view.entries.reversed().compactMap { entry -> Peer? in
                    guard case let .MessageEntry(data) = entry else { return nil }
                    return data.renderedPeer.chatMainPeer
                }
            }
        }
        finding.set((found |> deliverOnMainQueue).start(next: { [weak self, weak screen] in self?.show($0, on: screen) }))
    }

    private func show(_ found: [Peer], on screen: Screen?) {
        let offered = Self.offered(found, request, own: account.peerId)
        for peer in offered { peers[peer.id] = peer }
        let rows = offered.isEmpty ? [["id": "empty", "kind": "searchEmpty", "index": 0, "icon": "icon.emptySearch", "iconWidth": 84, "iconHeight": 82]] : offered.enumerated().map { row($0.element, $0.offset) }
        screen?.change(0) { runtime in
            runtime.set("list", ["ready": true, "revision": 0, "items": .list(rows)])
            runtime.handle("change", ["list"])
        }
    }

    private func row(_ peer: Peer, _ index: Int) -> Value {
        let id = String(peer.id.toInt64()), user = peer as? TelegramUser
        return ["id": .string("peer:" + id), "kind": "peer", "index": .int(index), "peerId": .string(id), "title": .string(labels.person(peer)), "shortTitle": .string(user?.firstName ?? labels.person(peer)), "avatar": .string(avatars.name(peer)),
                "enabled": true, "ignoreStatus": true, "actions": [], "verified": .bool(peer.isVerified), "premium": .bool(peer.isPremium), "scam": .bool(peer.isScam), "fake": .bool(peer.isFake)]
    }
}

extension ClientPages {
    func pick(_ request: ClientPicker.Request, _ done: @escaping ([String], [PeerId: Peer]) -> Void) {
        let picker = ClientPicker(request, account: account.account, labels: labels, avatars: avatars)
        guard let screen = make("app.peer_picker", picker.state, extend: { picker.install($0) }) else { return }
        picker.start(screen)
        show(screen, title: request.title, focus: ["search"]) { done($0.asList?.compactMap(\.asString) ?? [], picker.peers) }
    }
}

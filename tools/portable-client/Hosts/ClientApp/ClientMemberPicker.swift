import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientMemberPicker {
    struct Person {
        let peer: Peer
        let presence: TelegramUserPresence?
        let isEnabled: Bool
    }

    static let state: [String: Value] = ["initData": ["ready": true, "selected": [], "limit": 1, "okTitle": "", "preventsConcurrent": true, "isNewGroup": false, "maxGroupMembers": 0, "maxSupergroupMembers": 0]]

    private let engine: TelegramEngine
    private let account: PeerId
    private let peers: ClientPeers
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let excluding: Set<PeerId>
    private let query = ValuePromise("", ignoreRepeated: true)
    private let finding = MetaDisposable()
    private var seen: [String: Peer] = [:]

    init(_ engine: TelegramEngine, account: PeerId, peers: ClientPeers, labels: ClientLabels, avatars: ClientAvatars, excluding: Set<PeerId>) {
        (self.engine, self.account, self.peers, self.labels, self.avatars, self.excluding) = (engine, account, peers, labels, avatars, excluding)
    }

    deinit { finding.dispose() }

    func person(_ picked: Value) -> Peer? { picked.asList?.first?.asString.flatMap { seen[$0] } }

    func install(_ libraries: LoomLibraries) {
        libraries.implementAsync("peers.cache") { _, call in call.reply() }
        libraries.implementAsync("ui.request") { [self] arguments, call in
            let command = arguments.first?.asList ?? []
            switch command.first?.asString {
            case "search": query.set((command.last?.asString ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            case "confirm" where command.count == 3: call.send(command[1].asString ?? "", [true, command[2]])
            default: break
            }
            call.reply()
        }
    }

    func start(_ screen: Screen) {
        let account = account, excluding = excluding, labels = labels, engine = engine, peers = peers
        let contacts = engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: true))
        let people = query.get() |> mapToSignal { text -> Signal<([Person], Bool), NoError> in
            let remote = Signal<[Peer], NoError>.single([]) |> then(peers.search(text) |> delay(0.2, queue: .mainQueue()))
            let found = text.isEmpty ? .single([]) : combineLatest(engine.contacts.searchLocalPeers(query: text) |> map { $0.compactMap { $0.peer?._asPeer() } }, remote) |> map { $0 + $1 }
            return combineLatest(queue: .mainQueue(), contacts, found) |> map { contacts, found in
                let named = contacts.peers.map { $0._asPeer() }.sorted { labels.person($0).localizedCaseInsensitiveCompare(labels.person($1)) == .orderedAscending }
                return (Self.people(text.isEmpty ? named : found, presences: contacts.presences.mapValues { $0._asPresence() }, account: account, excluding: excluding), !text.isEmpty)
            }
        }
        finding.set((people |> deliverOnMainQueue).start(next: { [weak self, weak screen] in self?.show($0, searched: $1, on: screen) }))
    }

    static func people(_ peers: [Peer], presences: [PeerId: TelegramUserPresence], account: PeerId, excluding: Set<PeerId>) -> [Person] {
        var seen: Set<PeerId> = [account]
        return peers.compactMap { peer in
            guard let user = peer as? TelegramUser, user.botInfo == nil, !user.isDeleted, seen.insert(user.id).inserted else { return nil }
            return Person(peer: user, presence: presences[user.id], isEnabled: !excluding.contains(user.id))
        }
    }

    private func show(_ people: [Person], searched: Bool, on screen: Screen?) {
        let now = Int32(Date().timeIntervalSince1970)
        let rows = people.enumerated().map { index, person -> Value in
            let user = person.peer, id = String(user.id.toInt64())
            var online = false
            if case let .present(until)? = person.presence?.status { online = until > now }
            seen[id] = user
            return ["id": .string("peer:" + id), "kind": "peer", "peerId": .string(id), "index": .int(index), "title": .string(labels.person(user)), "shortTitle": .string((user as? TelegramUser)?.firstName ?? labels.person(user)),
                    "avatar": .string(avatars.name(user)), "enabled": .bool(person.isEnabled), "actions": [], "addressName": user.addressName.map { .string($0) } ?? .null, "bot": false, "channel": false, "group": false, "account": false,
                    "presence": person.presence.map { .string(labels.presence($0)) } ?? .null, "presenceAccent": .bool(online), "verified": .bool(user.isVerified), "scam": .bool(user.isScam), "fake": .bool(user.isFake),
                    "premium": .bool(user.isPremium), "ignoreStatus": false, "grayAccent": false, "selectLeft": false, "passLeft": false]
        }
        let empty: Value = ["id": "searchEmpty", "kind": "searchEmpty", "index": 0, "icon": "icon.emptySearch", "iconWidth": 60, "iconHeight": 60]
        screen?.show(["list": ["ready": true, "revision": 0, "items": .list(rows.isEmpty && searched ? [empty] : rows)]])
    }
}

extension ClientPages {
    func pickMember(_ title: String, excluding: Set<PeerId>, _ done: @escaping (Peer) -> Void) {
        let picker = ClientMemberPicker(account.engine, account: account.account.peerId, peers: account.peers, labels: labels, avatars: avatars, excluding: excluding)
        guard let screen = make("app.peer_picker", ClientMemberPicker.state, extend: { picker.install($0) }) else { return }
        picker.start(screen)
        show(screen, title: title, focus: ["search"]) { if let person = picker.person($0) { done(person) } }
    }
}

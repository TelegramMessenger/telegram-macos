import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientChats {
    private static let page = 60

    let account: Account
    let screen: Screen
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let source: ClientSource
    private let view = MetaDisposable()
    private var limit = ClientChats.page
    private var loaded = 0
    private var latest: ChatListView?
    private var typing: [PeerId: String] = [:]
    private let activity = MetaDisposable()
    private var supported: Set<String> = []
    private var chosen: ((Value) -> Void)?
    var onUnread: ((Int) -> Void)?

    init(_ app: ClientApp, account: Account, avatars: ClientAvatars, open: @escaping (PeerId) -> Void, menu: @escaping (PeerId) -> Void) throws {
        (self.account, self.avatars) = (account, avatars)
        labels = ClientLabels(app.strings, events: app.events, account: account.peerId)
        let source = ClientSource(["head": [], "pinned": [], "rest": [["id": "loading", "kind": "loading"]]])
        self.source = source
        var page: () -> Void = {}, offer: ([Value]) -> Void = { _ in }
        screen = try app.screen("chatlist.list", background: "card", libraries: { libraries in
            libraries.implementSource("chats.dialogRows") { _, _, emit in source.attach(emit) }
            libraries.implementAction("app.activateRow") { arguments, _ in
                guard let id = Self.peer(arguments.first?.asString ?? "") else { return }
                arguments.count > 1 && arguments[1].asString == "menu" ? menu(id) : open(id)
            }
            libraries.implementAction("chats.pageDialogs") { _, _ in page() }
            libraries.implementAction("ui.menu") { arguments, _ in offer(arguments.count > 1 ? arguments[1].asList ?? [] : []) }
        })
        avatars.attach(screen)
        page = { [weak self] in self?.more() }
        offer = { [weak self, weak app] items in
            guard let self, let chosen = self.chosen else { return }
            app?.choose(ClientMenus.kept(items, self.supported), chosen)
        }
        load()
        watch()
    }

    deinit {
        view.dispose()
        activity.dispose()
    }

    private func watch() {
        let postbox = account.postbox, labels = labels
        let titles = account.allPeerInputActivities() |> mapToSignal { spaces -> Signal<[PeerId: String], NoError> in
            postbox.transaction { transaction in
                var result: [PeerId: String] = [:]
                for (space, active) in spaces where space.category == .global {
                    result[space.peerId] = labels.activity(active.map { (transaction.getPeer($0.0), $0.1) }, group: labels.isGroup(transaction.getPeer(space.peerId)))
                }
                return result
            }
        }
        activity.set((titles |> deliverOnMainQueue).start(next: { [weak self] typing in
            guard let self, typing != self.typing else { return }
            self.typing = typing
            if let latest = self.latest { self.apply(latest) }
        }))
    }

    func menu(_ facts: [String: Value], _ supported: Set<String>, _ done: @escaping (Value) -> Void) {
        (self.supported, chosen) = (supported, done)
        screen.send("rowMenu", [.record(LoomRecord(facts))])
    }

    func select(_ peerId: PeerId) { screen.show(["selected": .string("chat-\(peerId.toInt64())")]) }

    private static func peer(_ id: String) -> PeerId? { id.hasPrefix("chat-") ? Int64(id.dropFirst(5)).map { PeerId($0) } : nil }

    var ids: [PeerId] {
        (latest?.entries ?? []).reversed().compactMap { entry in
            if case let .MessageEntry(data) = entry { return data.renderedPeer.peerId }
            return nil
        }
    }

    @discardableResult
    func more() -> Bool {
        guard loaded >= limit else { return false }
        limit += Self.page
        load()
        return true
    }

    private func load() {
        view.set((account.viewTracker.tailChatListView(groupId: .root, count: limit) |> deliverOnMainQueue).start(next: { [weak self] view, _ in self?.apply(view) }))
    }

    private func apply(_ view: ChatListView) {
        let entries = view.entries.reversed().compactMap { entry -> ChatListEntry.MessageEntryData? in
            if case let .MessageEntry(data) = entry { return data }
            return nil
        }
        loaded = view.entries.count
        latest = view
        var pinned: [[String: Value]] = [], rest: [[String: Value]] = []
        var totalUnread = 0
        for entry in entries {
            let count = Int(entry.readState?.state.count ?? 0)
            if count > 0, !entry.isRemovedFromTotalUnreadCount {
                totalUnread += count
            }
            if entry.index.pinningIndex != nil { pinned.append(row(entry, pinned: true)) } else { rest.append(row(entry, pinned: false)) }
        }
        onUnread?(totalUnread)
        func linked(_ rows: [[String: Value]]) -> Value {
            .list(rows.indices.map { index in
                var row = rows[index]
                if index + 1 < rows.count { row["next"] = rows[index + 1]["id"] }
                return .record(LoomRecord(row))
            })
        }
        let waiting = entries.isEmpty && !view.entries.isEmpty
        source.send(["head": [], "pinned": linked(pinned), "rest": waiting ? [["id": "loading", "kind": "loading"]] : linked(rest)])
    }

    private func row(_ entry: ChatListEntry.MessageEntryData, pinned: Bool) -> [String: Value] {
        let id = entry.renderedPeer.peerId, peer = entry.renderedPeer.chatMainPeer, message = entry.messages.first
        let title = labels.title(peer), unread = Int(entry.readState?.state.count ?? 0), marked = entry.readState?.state.isUnread == true
        let incoming = message?.effectivelyIncoming(account.peerId) ?? true
        let group = labels.isGroup(peer)
        let service = message.map { labels.service($0) != nil } ?? false
        let sender = !group || service ? "" : incoming ? message?.author.map(labels.title) ?? "" : labels.text("ChatList.You")
        let badge = unread > 0 ? String(unread) : marked ? " " : ""
        var row: [String: Value] = [
            "id": .string("chat-\(id.toInt64())"), "kind": "chat", "peerId": .string(String(id.toInt64())), "avatar": peer.map { .string(avatars.name($0)) } ?? .string("avatar:" + title), "title": .string(title), "titleColor": "text",
            "date": .string(message.map { labels.brief($0.timestamp) } ?? ""), "senderName": .string(sender),
            "text": [["text": .string(message.map { labels.preview($0).replacingOccurrences(of: "\n", with: " ") } ?? "")]],
            "typing": .string(typing[id] ?? ""), "badge": .string(badge), "label": .string(title), "tags": [], "timer": "", "topic": "", "topicIcon": "", "inset": 70, "canMove": false,
            "pinned": .bool(pinned), "muted": .bool(entry.isRemovedFromTotalUnreadCount), "failed": .bool(entry.hasFailed || message?.flags.contains(.Failed) == true), "online": .bool(online(entry.presence)),
            "peerStatus": status(peer),
        ]
        if let message, !incoming, !service, id != account.peerId {
            row["sending"] = .bool(message.flags.contains(.Unsent) || message.flags.contains(.Sending))
            row["outgoingRead"] = .bool(entry.readState?.state.isOutgoingMessageIndexRead(message.index) ?? false)
        }
        return row
    }

    private func online(_ presence: PeerPresence?) -> Bool {
        guard case let .present(until) = (presence as? TelegramUserPresence)?.status else { return false }
        return until > Int32(Date().timeIntervalSince1970)
    }

    private func status(_ peer: Peer?) -> Value {
        guard let peer, peer.isVerified || peer.isScam || peer.isFake || peer.isPremium else { return .null }
        return ["emoji": false, "verified": .bool(peer.isVerified), "scam": .bool(peer.isScam), "fake": .bool(peer.isFake), "premium": .bool(peer.isPremium), "width": 16]
    }
}

final class ClientSource {
    private var value: Value
    private var emits: [Int: (Value) -> Void] = [:]
    private var next = 0

    init(_ value: Value) { self.value = value }

    func attach(_ emit: @escaping (Value) -> Void) -> () -> Void {
        next += 1
        let id = next
        emits[id] = emit
        emit(value)
        return { [weak self] in self?.emits[id] = nil }
    }

    func send(_ value: Value) {
        self.value = value
        for emit in emits.values { emit(value) }
    }
}

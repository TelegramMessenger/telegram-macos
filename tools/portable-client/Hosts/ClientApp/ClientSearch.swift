import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSearch {
    private struct Hit {
        let peer: Peer
        var unread = 0
        var muted = false
        var presence: TelegramUserPresence?
        var subscribers: Int32?
    }

    private struct Found {
        var local: [Hit]?
        var known: [Hit]?
        var global: [Hit]?
        var messages: [Message]?
        var pages: SearchMessagesState?
        var complete = true
        var readStates: [PeerId: CombinedPeerReadState] = [:]
    }

    typealias Page = (messages: [Message], readStates: [PeerId: CombinedPeerReadState], complete: Bool, state: SearchMessagesState?)

    let screen: Screen
    private let account: Account
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let open: (PeerId, MessageId?) -> Void
    private let sample: Bool
    private let finding = MetaDisposable()
    private let recent = MetaDisposable()
    private let paging = MetaDisposable()
    private var query = ""
    private var source = "allChats"
    private var found = Found()
    private var loadingMore = false
    private lazy var list = screen.scroller
    private var shown: [String: (message: Message, row: Value)] = [:]

    init(_ app: ClientApp, account: Account, labels: ClientLabels, avatars: ClientAvatars, sample: Bool, open: @escaping (PeerId, MessageId?) -> Void) throws {
        self.account = account
        self.labels = labels
        self.avatars = avatars
        self.sample = sample
        self.open = open
        engine = TelegramEngine(account: account)
        var content: (String) -> Value = { _ in .null }
        screen = try app.screen("chatlist.search", background: "card", libraries: { $0.implement("app.rowContent") { content($0.first?.asString ?? "") } })
        content = { [weak self] in self?.shown[$0]?.row ?? .null }
        avatars.attach(screen)
        screen.emitted = { [weak self, weak app] name, arguments in
            guard let self, let app else { return false }
            return self.handle(name, arguments, app)
        }
        screen.settled = { [weak self] in
            self?.more()
            return false
        }
        showRecent()
    }

    deinit {
        finding.dispose()
        recent.dispose()
        paging.dispose()
    }

    func find(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != query else { return }
        query = text
        restart()
    }

    private func restart() {
        let searches = DisposableSet()
        finding.set(searches)
        paging.set(nil)
        loadingMore = false
        guard !query.isEmpty else { return showRecent() }
        recent.set(nil)
        found = Found(messages: found.messages, readStates: found.readStates)
        let query = query, postbox = account.postbox
        searches.add((engine.contacts.searchLocalPeers(query: query.lowercased()) |> mapToSignal { peers in Self.hits(postbox, peers.compactMap { $0.peer?._asPeer() }.map { ($0, nil) }) }
            |> deliverOnMainQueue).start(next: { [weak self] in self?.update { $0.local = $1 }($0) }))
        let remote: Signal<([Hit], [Hit]), NoError> = sample ? .single(([], [])) : engine.contacts.searchRemotePeers(query: query) |> delay(0.3, queue: .mainQueue()) |> mapToSignal { known, global in
            func hits(_ peers: [FoundPeer]) -> Signal<[Hit], NoError> { Self.hits(postbox, peers.map { ($0.peer._asPeer(), $0.subscribers) }) }
            return combineLatest(hits(known), hits(global)) |> map { ($0, $1) }
        }
        searches.add((remote |> deliverOnMainQueue).start(next: { [weak self] known, global in self?.update { ($0.known, $0.global) = $1 }((known, global)) }))
        searches.add((messages(after: nil) |> delay(0.3, queue: .mainQueue()) |> deliverOnMainQueue).start(next: { [weak self] page in
            self?.update { found, page in (found.messages, found.readStates, found.complete, found.pages) = (page.messages, page.readStates, page.complete, page.state) }(page)
        }))
    }

    private func messages(after state: SearchMessagesState?) -> Signal<Page, NoError> {
        if sample { return ClientSample.search(account.postbox, query) |> map { ($0, [:], true, nil) } }
        let scopes: [String: TelegramSearchPeersScope] = ["privateChats": .privateChats, "groupChats": .groups, "channels": .channels]
        let place = SearchMessagesLocation.general(scope: scopes[source] ?? .everywhere, groupId: nil, tags: nil, minDate: nil, maxDate: nil, folderId: nil, communityId: nil)
        return engine.messages.searchMessages(location: place, query: query, state: state, limit: 40) |> map { ($0.messages, $0.readStates, $0.completed, $1) }
    }

    private func more() {
        guard !loadingMore, !query.isEmpty, !found.complete, let pages = found.pages, let list, list.maxScrollOffset - list.scrollOffset.y < 400 else { return }
        loadingMore = true
        paging.set((messages(after: pages) |> deliverOnMainQueue).start(next: { [weak self] page in
            guard let self else { return }
            self.loadingMore = false
            let grown = page.messages.count > self.found.messages?.count ?? 0
            self.update { found, page in (found.messages, found.readStates, found.complete, found.pages) = (page.messages, page.readStates, page.complete || !grown, page.state) }(page)
        }))
    }

    private static func hits(_ postbox: Postbox, _ peers: [(Peer, Int32?)]) -> Signal<[Hit], NoError> {
        postbox.transaction { transaction in
            peers.map { peer, subscribers in
                let state = transaction.getCombinedPeerReadState(peer.id), settings = transaction.getPeerNotificationSettings(id: peer.id) as? TelegramPeerNotificationSettings
                return Hit(peer: peer, unread: Int(state?.count ?? 0), muted: settings?.isMuted ?? false, presence: transaction.getPeerPresence(peerId: peer.id) as? TelegramUserPresence, subscribers: subscribers)
            }
        }
    }

    private func update<T>(_ change: @escaping (inout Found, T) -> Void) -> (T) -> Void {
        { [weak self] value in
            guard let self else { return }
            change(&self.found, value)
            self.showFound()
        }
    }

    private func facts(_ hit: Hit) -> Value {
        let peer = hit.peer, channel = peer as? TelegramChannel, group = labels.isGroup(peer)
        var facts: [String: Value] = [
            "id": .string(String(peer.id.toInt64())), "title": .string(labels.person(peer)), "username": peer.addressName.map { .string($0) } ?? .null, "isChannel": .bool(channel != nil && !group), "isGroup": .bool(peer is TelegramGroup),
            "isSupergroup": .bool(channel != nil && group), "isVerified": .bool(peer.isVerified), "isScam": .bool(peer.isScam), "isFake": .bool(peer.isFake), "isPremium": .bool(peer.isPremium), "unread": .int(hit.unread), "muted": .bool(hit.muted),
            "compactTitle": .string((peer as? TelegramUser)?.firstName ?? labels.person(peer)), "isSecret": .bool(peer is TelegramSecretChat), "subscribers": hit.subscribers.map { .int(Int($0)) } ?? .null,
        ]
        if case let .present(until)? = hit.presence?.status { facts["online"] = .bool(until > Int32(Date().timeIntervalSince1970)) }
        if peer is TelegramUser {
            facts["status"] = .string((peer as? TelegramUser)?.botInfo != nil ? labels.text("Presence.bot") : labels.presence(hit.presence))
            if facts["online"]?.isTruthy == true { facts["statusColor"] = "accent" }
        }
        _ = avatars.name(peer)
        return .record(LoomRecord(facts))
    }

    private func show(_ snapshot: [String: Value]) { screen.send("applyRaw", [.record(LoomRecord(snapshot.merging(["accountPeerId": .string(String(account.peerId.toInt64()))]) { $1 }))]) }

    private func showRecent() {
        let postbox = account.postbox
        let top = engine.peers.recentPeers() |> mapToSignal { recent -> Signal<[Hit], NoError> in
            guard case let .peers(peers) = recent else { return .single([]) }
            return Self.hits(postbox, peers.map { ($0, nil) })
        }
        recent.set((combineLatest(postbox.loadedPeerWithId(account.peerId), top, engine.peers.recentlySearchedPeers()) |> deliverOnMainQueue).start(next: { [weak self] own, top, recents in
            guard let self, self.query.isEmpty else { return }
            let hits = recents.compactMap { item in
                item.peer.peer.map { Hit(peer: $0, unread: Int(item.unreadCount), muted: item.notificationSettings?.isMuted ?? false, presence: item.presence, subscribers: item.subpeerSummary.map { Int32($0.count) }) }
            }
            self.shown = [:]
            self.show(["mode": "recent", "accountPeer": self.facts(Hit(peer: own)), "topPeers": .list(top.map(self.facts)), "recentPeers": .list(hits.map(self.facts))])
        }))
    }

    private func showFound() {
        guard !query.isEmpty, let local = found.local else { return }
        let messages = found.messages ?? []
        shown = [:]
        let rows = messages.map { message -> Value in
            let id = "message.\(message.id.peerId.toInt64()).\(message.id.id)"
            shown[id] = (message, row(message, id))
            return ["id": .string(id), "peerId": .string(String(message.id.peerId.toInt64())), "sig": .string(id), "version": .int(0)]
        }
        show(["mode": "active", "query": .string(query), "target": "common", "listType": "", "includeChats": true, "hasTags": false, "localPeers": .list(local.map(facts)), "remoteLocalPeers": .list((found.known ?? []).map(facts)),
              "remoteGlobalPeers": .list((found.global ?? []).map(facts)), "messages": .list(rows), "messagesSource": .string(source), "loading": .bool(found.known == nil || found.messages == nil)])
    }

    private func row(_ message: Message, _ id: String) -> Value {
        let peer = message.peers[message.id.peerId], own = message.id.peerId == account.peerId, outgoing = !message.effectivelyIncoming(account.peerId) && !own
        let authored = labels.isGroup(peer), title = own ? labels.text("Peer.SavedMessages") : labels.person(peer), preview = labels.preview(message).replacingOccurrences(of: "\n", with: " ")
        let author = authored ? message.author.map { $0.id == account.peerId ? labels.text("ChatList.You") : labels.person($0) } ?? "" : "", date = labels.brief(message.timestamp)
        let read = found.readStates[message.id.peerId]?.isOutgoingMessageIndexRead(message.index) ?? true
        return ["id": .string(id), "token": 0, "kind": "message", "height": 70, "divider": true, "title": .string(title), "titleColor": "text", "date": .string(date), "avatar": .string(own ? ClientAvatars.saved : peer.map(avatars.name) ?? ""),
                "hasAuthor": .bool(!author.isEmpty), "author": [["text": .string(author)]], "preview": [["text": .string(preview)]], "messageState": .string(outgoing ? read ? "icon.chatListRead" : "icon.chatListSent" : ""),
                "label": .string([title, author, preview, date].filter { !$0.isEmpty }.joined(separator: ", "))]
    }

    private func handle(_ name: String, _ arguments: [Value], _ app: ClientApp) -> Bool {
        let id = arguments.first?.asString ?? "", peer = id.split(separator: ".").last.flatMap { Int64($0) }.map { PeerId($0) }
        switch name {
        case "open":
            if let message = shown[id]?.message { return visit(message.id.peerId, message.id) }
            return visit(id == "saved" ? account.peerId : peer, nil)
        case "popular": return visit(arguments.last?.asString.flatMap { Int64($0) }.map { PeerId($0) }, nil)
        case "control":
            guard let peer else { return true }
            if query.isEmpty { let _ = engine.peers.removeRecentlySearchedPeer(peerId: peer).start() } else { return visit(peer, nil) }
        case "separator":
            app.ask(ClientDialog(text: labels.text("Search.Confirm.ClearHistory"), destructive: true)) { [weak self] in
                if $0 == "ok" { let _ = self?.engine.peers.clearRecentlySearchedPeers().start() }
            }
        case "toggleReveal": screen.send("toggleReveal", [arguments.first ?? .null, .null])
        case "messageSource":
            source = arguments.last?.asString ?? source
            restart()
        default: break
        }
        return true
    }

    private func visit(_ peer: PeerId?, _ message: MessageId?) -> Bool {
        guard let peer else { return true }
        if message == nil { let _ = engine.peers.addRecentlySearchedPeer(peerId: peer).start() }
        open(peer, message)
        return true
    }
}

import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientChats {
    private enum Content { case chats(ChatListView), topics(ClientForum) }

    private static let page = 60

    let account: Account
    let screen: Screen
    let topics: ClientTopics
    private unowned let app: ClientApp
    private let folders: ClientFolders
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let source: ClientSource
    private let view = MetaDisposable()
    private var places = ClientPlaces()
    private var filled: ClientPlace?
    private var isRestoring = false
    private var opened: PeerAndThreadId?
    private var loaded = 0
    private var latest: Content?
    private var typing: [PeerActivitySpace: String] = [:]
    private let activity = MetaDisposable()
    private var supported: Set<String> = []
    private var chosen: ((Value) -> Void)?
    private let forumMenu: ClientForumMenu
    var command: (PeerId, String) -> Void = { _, _ in }

    init(_ app: ClientApp, client: ClientAccount, media: ClientMedia, avatars: ClientAvatars, open: @escaping (PeerAndThreadId, _ isForum: Bool) -> Void, menu: @escaping (PeerAndThreadId) -> Void) throws {
        let account = client.account
        (self.app, self.account, self.avatars) = (app, account, avatars)
        let topics = ClientTopics(app, account: account, media: media)
        self.topics = topics
        labels = ClientLabels(app.strings, events: app.events, account: account.peerId)
        let source = ClientSource(["head": [], "pinned": [], "rest": [["id": "loading", "kind": "loading"]]])
        self.source = source
        var page: () -> Void = {}, offer: ([Value]) -> Void = { _ in }, tap: (String, Bool) -> Void = { _, _ in }, choose: (Int32) -> Void = { _ in }
        folders = try ClientFolders(app, client: client, media: media) { choose($0) }
        forumMenu = try ClientForumMenu(app, account: account.peerId)
        let measure = ClientMeasure()
        var disable: (PeerId) -> Void = { _ in }
        screen = try app.screen("chatlist.list", background: "card", libraries: { libraries in
            measure.install(libraries)
            libraries.implementSource("chats.dialogRows") { _, _, emit in source.attach(emit) }
            libraries.implementAction("app.activateRow") { arguments, _ in tap(arguments.first?.asString ?? "", arguments.count > 1 && arguments[1].asString == "menu") }
            libraries.implementAction("chats.pageDialogs") { _, _ in page() }
            libraries.implementAsync("peers.setForum") { arguments, call in
                if let id = arguments.first?.asString.flatMap({ Int64($0) }) { disable(PeerId(id)) }
                call.reply(.null)
            }
            libraries.implementAction("ui.menu") { arguments, _ in offer(arguments.count > 1 ? arguments[1].asList ?? [] : []) }
        })
        measure.screen = screen
        screen.draw { [weak screen] name, canvas, rect in topics.draw(name, canvas, rect, on: screen) || avatars.draw(name, canvas, rect, on: screen) || media.custom(name, canvas, rect, on: screen) }
        screen.settled = { [weak self] in self?.restore() ?? false }
        screen.resized = { [weak screen] in screen?.show(["viewportWidth": .double(Double($0.width)), "viewportHeight": .double(Double($0.height))]) }
        page = { [weak self] in self?.more() }
        disable = { [weak self] in self?.command($0, "disable") }
        forumMenu.chosen = { [weak self] in self?.command($0, $1) }
        screen.emitted = { [weak self] name, _ in
            guard name == "newTopic", let self, case let .forum(id) = self.places.current else { return false }
            self.command(id, "forumNewTopic")
            return true
        }
        choose = { [weak self] in self?.enter(.folder($0)) }
        tap = { [weak self] id, isMenu in
            if let place = PeerAndThreadId(row: id) { isMenu ? menu(place) : open(place, self?.isForum(place) == true) } else if id == "archive", !isMenu { self?.enter(.archive) }
        }
        offer = { [weak self, weak app] items in
            guard let self, let chosen = self.chosen else { return }
            app?.choose(ClientMenus.kept(items, self.supported), chosen)
        }
        folders.changed = { [weak self] in self?.refold() }
        app.place(folders.screen, "folders")
        load()
        watch()
    }

    deinit {
        view.dispose()
        activity.dispose()
    }

    private func watch() {
        let postbox = account.postbox, labels = labels
        let titles = account.allPeerInputActivities() |> mapToSignal { spaces -> Signal<[PeerActivitySpace: String], NoError> in
            postbox.transaction { transaction in
                var result: [PeerActivitySpace: String] = [:]
                for (space, active) in spaces {
                    result[space] = labels.activity(active.map { (transaction.getPeer($0.0), $0.1) }, group: labels.isGroup(transaction.getPeer(space.peerId)))
                }
                return result
            }
        }
        activity.set((titles |> deliverOnMainQueue).start(next: { [weak self] typing in
            guard let self, typing != self.typing else { return }
            self.typing = typing
            if let latest = self.latest { self.fill(latest) }
        }))
    }

    func menu(_ facts: [String: Value], _ supported: Set<String>, _ done: @escaping (Value) -> Void) {
        (self.supported, chosen) = (supported, done)
        screen.send("rowMenu", [.record(LoomRecord(facts))])
    }

    func select(_ place: PeerAndThreadId?) {
        opened = place
        present()
    }

    var folder: ChatListFilter? {
        guard case let .folder(id) = places.current, id != 0 else { return nil }
        return folders.tabs.first { $0.filter.id == id }?.filter
    }

    private func isForum(_ place: PeerAndThreadId) -> Bool {
        guard place.threadId == nil, case let .chats(view)? = latest else { return false }
        return view.entries.contains { entry in
            if case let .MessageEntry(data) = entry { return data.renderedPeer.peerId == place.peerId && ClientTopics.isListed(data.renderedPeer.peer, nil) }
            return false
        }
    }

    func enter(_ place: ClientPlace) { go { $0.open(place) } }

    func back() { go { $0.back() } }

    func toggle(_ peerId: PeerId) { places.current == .forum(peerId) ? back() : enter(.forum(peerId)) }

    func leave(_ peerId: PeerId) {
        if places.current == .forum(peerId) { back() }
    }

    private func go(_ change: (inout ClientPlaces) -> Void) {
        if filled == places.current, let list = screen.scroller { places.spot.offset = Double(list.scrollOffset.y) }
        change(&places)
        folders.select(places.folder)
        present()
        load()
    }

    private func refold() {
        if app.screens["folders"] !== folders.screen { app.place(folders.screen, "folders") }
        app.show(["folders": .bool(!folders.tabs.isEmpty), "sidebar": .bool(folders.sidebar)])
        if places.folder != 0, !folders.tabs.contains(where: { $0.filter.id == places.folder }) { go { $0.leaveFolder() } }
    }

    private func present() {
        var row = opened.map { PeerAndThreadId(peerId: $0.peerId, threadId: nil).row } ?? "", place = Value.null
        switch places.current {
        case .folder: break
        case .archive: place = ["title": .string(labels.text("ChatList.ArchivedChats")), "forum": ""]
        case let .forum(id):
            if let opened, opened.peerId == id { row = opened.row }
            var title = ""
            if case let .topics(forum)? = latest, forum.peer?.id == id { title = labels.title(forum.peer) }
            place = ["title": .string(title), "forum": .string(String(id.toInt64()))]
            if forumMenu.forum?.peer?.id != id { forumMenu.forum = nil }
        }
        app.place(place.fields?["forum"]?.asString?.isEmpty == false ? forumMenu.screen : nil, ClientForumMenu.part)
        screen.show(["selected": .string(row)])
        app.show(["place": place])
    }

    private func restore() -> Bool {
        guard isRestoring, let list = screen.scroller else { return false }
        isRestoring = false
        list.scrollOffset.y = min(CGFloat(places.spot.offset), list.maxScrollOffset)
        return true
    }

    var ids: [PeerId] {
        guard case let .chats(view)? = latest else { return [] }
        return view.entries.reversed().compactMap { entry in
            if case let .MessageEntry(data) = entry { return data.renderedPeer.peerId }
            return nil
        }
    }

    @discardableResult
    func more() -> Bool {
        guard filled == places.current, loaded >= places.spot.limit else { return false }
        places.spot.limit += Self.page
        load()
        return true
    }

    private func load() {
        let tracker: AccountViewTracker = account.viewTracker, limit = places.spot.limit, place = places.current, content: Signal<Content, NoError>
        switch place {
        case let .folder(id): content = folders.predicate(id) |> mapToSignal { tracker.tailChatListView(groupId: .root, filterPredicate: $0, count: limit) } |> map { .chats($0.0) }
        case .archive: content = tracker.tailChatListView(groupId: Namespaces.PeerGroup.archive, count: limit) |> map { .chats($0.0) }
        case let .forum(id): content = topics.forum(id) |> map { .topics($0) }
        }
        view.set((content |> deliverOnMainQueue).start(next: { [weak self] in self?.apply($0, at: place) }))
    }

    private func apply(_ content: Content, at place: ClientPlace) {
        guard place == places.current else { return }
        switch content {
        case let .chats(view): if place == .archive, view.entries.isEmpty { return back() }
        case let .topics(forum): if let peer = forum.peer, ClientTopics.view(peer, nil) == .none { return back() }
        }
        if filled != place { (filled, isRestoring) = (place, true) }
        latest = content
        fill(content)
        if case .forum = place { present() }
    }

    private func fill(_ content: Content) {
        switch content {
        case let .chats(view): fill(view)
        case let .topics(forum): fill(forum)
        }
    }

    private func linked(_ rows: [[String: Value]]) -> Value {
        .list(rows.indices.map { index in
            var row = rows[index]
            if index + 1 < rows.count { row["next"] = rows[index + 1]["id"] }
            return .record(LoomRecord(row))
        })
    }

    private func fill(_ forum: ClientForum) {
        guard case let .forum(id) = filled else { return }
        forumMenu.forum = forum
        let topics = forum.topics.prefix(places.spot.limit)
        loaded = topics.count
        let rows = topics.map { self.topics.row($0, of: id, typing: typing[PeerActivitySpace(peerId: id, category: .thread($0.id))] ?? "") }
        let rest: Value = !rows.isEmpty ? linked(rows) : forum.isLoading ? [["id": "loading", "kind": "loading"]] : [["id": "empty", "kind": "empty", "isForum": true, "forumId": .string(String(id.toInt64())), "isCreator": .bool((forum.peer as? TelegramChannel)?.flags.contains(.isCreator) == true)]]
        source.send(["head": [], "pinned": [], "rest": rest])
    }

    private func fill(_ view: ChatListView) {
        let entries = view.entries.reversed().compactMap { entry -> ChatListEntry.MessageEntryData? in
            if case let .MessageEntry(data) = entry { return data }
            return nil
        }
        loaded = view.entries.count
        var pinned: [[String: Value]] = [], rest: [[String: Value]] = []
        for entry in entries {
            if entry.index.pinningIndex != nil { pinned.append(row(entry, pinned: true)) } else { rest.append(row(entry, pinned: false)) }
        }
        let waiting = entries.isEmpty && !view.entries.isEmpty, isEmpty = view.entries.isEmpty && filled != .all
        let head: Value = filled == .all ? .list(view.groupEntries.filter { $0.groupId == Namespaces.PeerGroup.archive }.map(labels.archive)) : []
        source.send(["head": head, "pinned": linked(pinned), "rest": waiting ? [["id": "loading", "kind": "loading"]] : isEmpty ? [["id": "empty", "kind": "empty", "isFolder": true]] : linked(rest)])
    }

    private func row(_ entry: ChatListEntry.MessageEntryData, pinned: Bool) -> [String: Value] {
        let id = entry.renderedPeer.peerId, peer = entry.renderedPeer.chatMainPeer, message = entry.messages.first
        let title = labels.title(peer), unread = Int(entry.readState?.state.count ?? 0), marked = entry.readState?.state.isUnread == true
        let badge = unread > 0 ? String(unread) : marked ? " " : "", typing = typing[PeerActivitySpace(peerId: id, category: .global)] ?? ""
        let topic = entry.forumTopicData?.info.data.get(MessageHistoryThreadData.self)?.info.title ?? ""
        let fields: [String: Value] = [
            "id": .string("chat-\(id.toInt64())"), "kind": "chat", "peerId": .string(String(id.toInt64())), "avatar": peer.map { .string(avatars.name($0)) } ?? .string("avatar:" + title), "title": .string(title), "titleColor": "text",
            "typing": .string(typing), "badge": .string(badge), "label": .string(title), "tags": [], "timer": "", "topic": .string(topic), "topicIcon": "", "inset": 70, "canMove": false, "forum": .bool(ClientTopics.isListed(peer, nil)),
            "pinned": .bool(pinned), "muted": .bool(entry.isRemovedFromTotalUnreadCount), "failed": .bool(entry.hasFailed || message?.flags.contains(.Failed) == true), "online": .bool(online(entry.presence)),
            "peerStatus": status(peer),
        ]
        var row = labels.line(message, group: labels.isGroup(peer)).merging(fields) { $1 }
        if let draftText = ClientDraftSync.previewText(from: entry.embeddedInterfaceState) {
            row["senderName"] = ""
            row["text"] = .list(ClientDraftSync.chatListSpans(label: labels.text("ChatList.Draft"), draftText: draftText))
            row["sending"] = nil
        } else if let message, row["sending"] != nil {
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

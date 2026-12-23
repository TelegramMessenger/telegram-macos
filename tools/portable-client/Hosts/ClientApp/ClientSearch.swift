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
    }

    let tabs: Screen
    let results: Screen
    private let feed: ClientSearchFeed
    private let directory: ClientSearchDirectory
    private let account: Account
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let open: (PeerId, Message?) -> Void
    private let sample: Bool
    private let finding = MetaDisposable()
    private let recent = MetaDisposable()
    private var query = ClientSearchQuery()
    private var found = Found()
    private let following = MetaDisposable()
    private var downloads: [Message] = []
    private var lists: (own: [Hit], suggested: [Hit])?
    private var postSearches: TelegramGlobalPostSearchState?
    private var shown: [String: (message: Message, row: Value)] = [:]

    init(_ app: ClientApp, account: Account, labels: ClientLabels, avatars: ClientAvatars, sample: Bool, open: @escaping (PeerId, Message?) -> Void) throws {
        self.account = account
        self.labels = labels
        self.avatars = avatars
        self.sample = sample
        self.open = open
        let engine = TelegramEngine(account: account)
        self.engine = engine
        directory = ClientSearchDirectory(account, engine: engine, sample: sample)
        feed = ClientSearchFeed { query, cursor in
            if sample { return ClientSample.search(account.postbox, query, after: cursor) }
            var state: SearchMessagesState?
            if case let .server(shown)? = cursor { state = shown }
            if let hashtag = query.hashtag, query.tab == .publicPosts {
                return engine.messages.searchHashtagPosts(hashtag: hashtag, state: state, limit: 40) |> map { ClientSearchPage(messages: $0.messages, readStates: $0.readStates, next: $0.completed ? nil : .server($1)) }
            }
            return engine.messages.searchMessages(location: query.location, query: query.text, state: state, limit: 40) |> map { ClientSearchPage(messages: $0.messages, readStates: $0.readStates, next: $0.completed ? nil : .server($1)) }
        }
        var content: (String) -> Value = { _ in .null }
        results = try app.screen("chatlist.search", background: "card", libraries: { $0.implement("app.rowContent") { content($0.first?.asString ?? "") } })
        tabs = try app.screen("chatlist.search-tabs", background: "card", libraries: { _ in })
        content = { [weak self] in self?.shown[$0]?.row ?? .null }
        tabs.emitted = { [weak self] name, arguments in
            guard name == "selectTab", let tab = arguments.first?.asString.flatMap(ClientSearchTab.init) else { return false }
            self?.change { $0.tab = tab }
            return true
        }
        showTabs()
        feed.changed = { [weak self] in self?.showFound() }
        avatars.attach(results)
        results.emitted = { [weak self, weak app] name, arguments in
            guard let self, let app else { return false }
            return self.handle(name, arguments, app)
        }
        results.settled = { [weak self] in
            if let self, self.feed.canContinue, let list = self.results.scroller, list.maxScrollOffset - list.scrollOffset.y < 400 { self.feed.more() }
            return false
        }
        following.set((directory.downloads |> deliverOnMainQueue).start(next: { [weak self] in
            guard let self else { return }
            let had = !self.downloads.isEmpty
            self.downloads = $0
            if had == $0.isEmpty { self.change { _ in } }
            if self.query.tab == .downloads { self.showFound() }
        }))
        showRecent()
    }

    deinit {
        following.dispose()
        finding.dispose()
        recent.dispose()
    }

    func find(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text != query.text { change { $0.text = text } }
    }

    private func change(_ edit: (inout ClientSearchQuery) -> Void) {
        let old = query
        edit(&query)
        query.settle(hasDownloads: !downloads.isEmpty)
        showTabs()
        guard query != old else { return }
        let searches = DisposableSet(), postbox = account.postbox, typed = query.isRetyped(from: old)
        if !typed { results.send("invalidate", [false]) }
        finding.set(searches)
        recent.set(nil)
        guard query.isActive else {
            feed.stop()
            return showRecent()
        }
        found = query.findsPeers ? Found() : Found(local: [], known: [], global: [])
        if query.findsMessages { feed.search(query, typed: typed) } else { feed.stop() }
        if query.tab == .posts { followPosts(searches) }
        if query.tab.listsPeers, !query.findsPeers { return list(query.tab, searches) }
        guard query.findsPeers else { return showFound() }
        let tab = query.tab
        searches.add((engine.contacts.searchLocalPeers(query: query.text.lowercased()) |> mapToSignal { peers in Self.hits(postbox, peers.compactMap { $0.peer?._asPeer() }.filter(tab.lists).map { ($0, nil) }) }
            |> deliverOnMainQueue).start(next: { [weak self] in
                self?.found.local = $0
                self?.showFound()
            }))
        let remote: Signal<([Hit], [Hit]), NoError> = sample ? .single(([], [])) : engine.contacts.searchRemotePeers(query: query.text, scope: tab == .channels ? .channels : .everywhere) |> delay(0.3, queue: .mainQueue()) |> mapToSignal { known, global in
            func hits(_ peers: [FoundPeer]) -> Signal<[Hit], NoError> { Self.hits(postbox, peers.map { ($0.peer._asPeer(), $0.subscribers) }.filter { tab.lists($0.0) }) }
            return combineLatest(hits(known), hits(global)) |> map { ($0, $1) }
        }
        searches.add((remote |> deliverOnMainQueue).start(next: { [weak self] in
            guard let self else { return }
            (self.found.known, self.found.global) = $0
            self.showFound()
        }))
    }

    private func showTabs() {
        tabs.send("configureTabs", [["selected": .string(query.tab.rawValue), "hasDownloads": .bool(!downloads.isEmpty), "hasHashtag": .bool(query.chat == nil && query.hashtag != nil), "hasPeerTag": .bool(query.chat != nil)]])
    }

    private func list(_ tab: ClientSearchTab, _ searches: DisposableSet) {
        let postbox = account.postbox
        lists = nil
        searches.add(directory.refresh(tab))
        searches.add((directory.lists(tab) |> mapToSignal { lists in combineLatest(Self.hits(postbox, lists.own.map { ($0.peer, $0.subscribers) }), Self.hits(postbox, lists.suggested.map { ($0.peer, $0.subscribers) })) }
            |> deliverOnMainQueue).start(next: { [weak self] in
                self?.lists = ($0, $1)
                self?.showFound()
            }))
        showFound()
    }

    private func followPosts(_ searches: DisposableSet) {
        searches.add((directory.postSearches |> deliverOnMainQueue).start(next: { [weak self] in
            self?.postSearches = $0
            self?.showFound()
        }))
        if !query.isApproved { searches.add(directory.countPostSearches()) }
    }

    private static func hits(_ postbox: Postbox, _ peers: [(Peer, Int32?)]) -> Signal<[Hit], NoError> {
        postbox.transaction { transaction in
            peers.map { peer, subscribers in
                let state = transaction.getCombinedPeerReadState(peer.id), settings = transaction.getPeerNotificationSettings(id: peer.id) as? TelegramPeerNotificationSettings
                return Hit(peer: peer, unread: Int(state?.count ?? 0), muted: settings?.isMuted ?? false, presence: transaction.getPeerPresence(peerId: peer.id) as? TelegramUserPresence, subscribers: subscribers)
            }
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

    private func show(_ snapshot: [String: Value]) { results.send("applyRaw", [.record(LoomRecord(snapshot.merging(["accountPeerId": .string(String(account.peerId.toInt64()))]) { $1 }))]) }

    private func showRecent() {
        let postbox = account.postbox
        let top = engine.peers.recentPeers() |> mapToSignal { recent -> Signal<[Hit], NoError> in
            guard case let .peers(peers) = recent else { return .single([]) }
            return Self.hits(postbox, peers.map { ($0, nil) })
        }
        recent.set((combineLatest(postbox.loadedPeerWithId(account.peerId), top, engine.peers.recentlySearchedPeers()) |> deliverOnMainQueue).start(next: { [weak self] own, top, recents in
            guard let self, !self.query.isActive else { return }
            let hits = recents.compactMap { item in
                item.peer.peer.map { Hit(peer: $0, unread: Int(item.unreadCount), muted: item.notificationSettings?.isMuted ?? false, presence: item.presence, subscribers: item.subpeerSummary.map { Int32($0.count) }) }
            }
            self.shown = [:]
            self.show(["mode": "recent", "accountPeer": self.facts(Hit(peer: own)), "topPeers": .list(top.map(self.facts)), "recentPeers": .list(hits.map(self.facts))])
        }))
    }

    private func showFound() {
        guard query.isActive, let local = found.local else { return }
        shown = [:]
        if query.tab.listsPeers, !query.findsPeers { return showLists() }
        let rows = messages.map { message -> Value in
            let id = "message.\(message.id.peerId.toInt64()).\(message.id.id)"
            shown[id] = (message, row(message, id))
            return ["id": .string(id), "peerId": .string(String(message.id.peerId.toInt64())), "sig": .string(id), "version": .int(0)]
        }
        if query.tab == .posts {
            let state = postSearches.map { ["totalFree": .int(Int($0.totalFreeSearches)), "remaining": .int(Int($0.remainingFreeSearches)), "price": .int(Int($0.price.value))] as Value } ?? .null
            return show(["mode": "globalPosts", "query": .string(query.text), "approvedGlobalPosts": .bool(query.isApproved), "postState": state, "messages": .list(rows), "loading": .bool(feed.isSearching)])
        }
        show(["mode": "active", "query": .string(query.text), "target": "common", "listType": "", "includeChats": true, "hasTags": .bool(!query.findsPeers), "localPeers": .list(local.map(facts)), "remoteLocalPeers": .list((found.known ?? []).map(facts)),
              "remoteGlobalPeers": .list((found.global ?? []).map(facts)), "messages": .list(rows), "messagesSource": .string(query.chat == nil && query.tab.takesFilters ? query.source : ""), "loading": .bool(found.known == nil || feed.isSearching)])
    }

    private var messages: [Message] {
        guard query.tab == .downloads else { return feed.messages }
        let text = query.text.lowercased()
        return text.isEmpty ? downloads : downloads.filter { message in
            ([message.text, labels.preview(message)] + message.media.compactMap { ($0 as? TelegramMediaFile)?.fileName }).contains { $0.lowercased().contains(text) }
        }
    }

    private func showLists() {
        guard let lists else { return show(["mode": "active", "query": "", "target": "common", "hasTags": true, "messagesSource": "", "loading": true]) }
        let own = Value.list(lists.own.map(facts)), suggested = Value.list(lists.suggested.map(facts))
        if query.tab == .apps { show(["mode": "directoryBots", "query": "", "recentBots": own, "recommendedBots": suggested]) } else { show(["mode": "directoryChannels", "query": "", "localChannels": own, "recommendedChannels": suggested]) }
    }

    private func approve(_ app: ClientApp) {
        guard let postSearches else { return app.ask(ClientDialog(text: labels.text("GlobalSearch.Empty.Desc.PremiumRequired"), single: true)) { _ in } }
        guard postSearches.remainingFreeSearches > 0 else { return app.ask(ClientDialog(text: labels.text("GlobalSearch.Empty.Title.LimitReached"), single: true)) { _ in } }
        change { $0.approve() }
    }

    private func row(_ message: Message, _ id: String) -> Value {
        let peer = message.peers[message.id.peerId], own = message.id.peerId == account.peerId, outgoing = !message.effectivelyIncoming(account.peerId) && !own
        let authored = labels.isGroup(peer), title = own ? labels.text("Peer.SavedMessages") : labels.person(peer), preview = labels.preview(message).replacingOccurrences(of: "\n", with: " ")
        let author = authored ? message.author.map(labels.sender) ?? "" : "", date = labels.brief(message.timestamp)
        let read = feed.isRead(message)
        return ["id": .string(id), "token": 0, "kind": "message", "height": 70, "divider": true, "title": .string(title), "titleColor": "text", "date": .string(date), "avatar": .string(own ? ClientAvatars.saved : peer.map(avatars.name) ?? ""),
                "hasAuthor": .bool(!author.isEmpty), "author": [["text": .string(author)]], "preview": [["text": .string(preview)]], "messageState": .string(outgoing ? read ? "icon.chatListRead" : "icon.chatListSent" : ""),
                "label": .string([title, author, preview, date].filter { !$0.isEmpty }.joined(separator: ", "))]
    }

    private func handle(_ name: String, _ arguments: [Value], _ app: ClientApp) -> Bool {
        let id = arguments.first?.asString ?? "", peer = id.split(separator: ".").last.flatMap { Int64($0) }.map { PeerId($0) }
        switch name {
        case "open":
            if let message = shown[id]?.message { return visit(message.id.peerId, message) }
            return visit(id == "saved" ? account.peerId : peer, nil)
        case "popular": return visit(arguments.last?.asString.flatMap { Int64($0) }.map { PeerId($0) }, nil)
        case "control":
            guard let peer else { return true }
            guard query.isActive else {
                let _ = engine.peers.removeRecentlySearchedPeer(peerId: peer).start()
                return true
            }
            if [found.local, found.known, found.global].contains(where: { $0?.contains { $0.peer.id == peer } == true }) {
                change {
                    $0.text = ""
                    $0.limit(to: peer)
                }
                app.show(["search": ""])
            }
        case "separator":
            if query.isActive { break }
            app.ask(ClientDialog(text: labels.text("Search.Confirm.ClearHistory"), destructive: true)) { [weak self] in
                if $0 == "ok" { let _ = self?.engine.peers.clearRecentlySearchedPeers().start() }
            }
        case "toggleReveal": results.send("toggleReveal", [arguments.first ?? .null, .null])
        case "approve": approve(app)
        case "disclaimer":
            let texts = ["Header", "Text", "ok"].map { labels.text("Bot.Grossing.Disclaimer.Alert.\($0)") }
            let plain = texts[1].replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)|\*\*"#, with: "$1", options: .regularExpression)
            app.ask(ClientDialog(title: texts[0], text: plain, ok: texts[2], single: true)) { _ in }
        case "messageSource":
            change { $0.source = arguments.last?.asString ?? ClientSearchQuery.everywhere }
        default: break
        }
        return true
    }

    private func visit(_ peer: PeerId?, _ message: Message?) -> Bool {
        guard let peer else { return true }
        if message == nil { let _ = engine.peers.addRecentlySearchedPeer(peerId: peer).start() }
        open(peer, message)
        return true
    }
}

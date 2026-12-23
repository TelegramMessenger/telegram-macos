import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientNews {
    struct Post {
        let key: String
        let channel: TelegramChannel
        let target: MessageId
        let body: Message
        let messages: [Message]
        let date: Int32

        static func resolve(_ entries: [EngineFeedEntry], in resolved: NewsResolvedMessages, hidden: Set<PeerId>, settings: ContentSettings) -> [Post] {
            var seen = Set<String>()
            return entries.compactMap { entry in
                guard !hidden.contains(entry.peerId), let channel = resolved.peers[entry.peerId] as? TelegramChannel,
                      case .broadcast = channel.info, channel.participationStatus != .kicked,
                      channel.participationStatus == .member || channel.flags.contains(.isInNews) || channel.addressName != nil,
                      channel.restrictionText(platform: "all", contentSettings: settings) == nil,
                      !channel.hasSensitiveContent(platform: "all", contentSettings: settings) else { return nil }
                let items = entry.messageIds.compactMap { $0.peerId == entry.peerId ? resolved.messages[$0] : nil }
                guard let first = items.first, !items.contains(where: { message in
                    if message.isSensitiveContent(platform: "all", contentSettings: settings) || message.media.contains(where: { $0 is TelegramMediaAction }) { return true }
                    return message.restrictedContentAttribute?.rules.contains(where: {
                        $0.appliesTo(platform: "all", contentSettings: settings) && !settings.ignoreContentRestrictionReasons.contains($0.reason)
                    }) == true
                }) else { return nil }
                let key = newsPostIdentity(entry)
                guard seen.insert(key).inserted else { return nil }
                return Post(key: key, channel: channel, target: first.id, body: items.first { !$0.text.isEmpty } ?? first, messages: items, date: entry.position.date)
            }
        }
    }

    struct OlderPage {
        private var bottom: EngineFeedPosition?
        private var window: Int?

        mutating func needsRetry(after last: EngineFeedPosition?, window: Int, loading: Bool, more: Bool) -> Bool {
            if loading || self.window != window || bottom != last || !more {
                self.window = window
                bottom = loading ? last : nil
                return false
            }
            return bottom != nil
        }
    }

    struct AddedTop {
        private var position: EngineFeedPosition?
        private var anchor: Int?

        mutating func load(_ first: EngineFeedPosition?, key: Int?) -> Bool {
            guard let first, first != position else { return false }
            position = first
            anchor = key
            return true
        }

        mutating func restore(_ first: EngineFeedPosition?, atTop: Bool) -> Int? {
            guard atTop else {
                self = AddedTop()
                return nil
            }
            guard first != position else { return nil }
            defer { self = AddedTop() }
            return anchor
        }
    }

    private struct Page {
        let entries: [EngineFeedEntry]
        let loading: Bool
        let failed: Bool
        let more: Bool
        var newer = false
        var retryOlder = false
    }

    let screen: Screen
    private unowned let app: ClientApp
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let record: ClientNewsRecord
    private let reactions: ClientNewsReactions
    private let sample: Postbox?
    private let hidden: Signal<Set<PeerId>, NoError>
    private unowned let main: ClientMain
    private let rows = [ClientSource([]), ClientSource([])]
    private let matches = ClientSource(.null)
    private let pill = ClientSource(["unreadAbove": .null, "phase": "idle", "animated": false])
    private let settings = MetaDisposable()
    private let content = MetaDisposable()
    private let opening = MetaDisposable()
    private let replacement = MetaDisposable()
    private var recommended: ForYouFeedContext?
    private var subscriptions: AddedFeedContext?
    private var added = false
    private var selected = false
    private var started = false
    private var active = true
    private var visible = true
    private var expanded = true
    private var query = ""
    private var posts: [Post] = []
    private var keys: [String: Int] = [:]
    private var nextKey = 1
    private var page: Page?
    private var focused: Int?
    private var target: (key: Int, top: CGFloat)?
    private var reactionAccess = ClientNewsReactions.Access()
    private var offer = false
    private var toTop = false
    private var loadingAfter: EngineFeedPosition?
    private var addedTop = AddedTop()
    private var width: CGFloat = 600
    private var height: CGFloat = 440
    private var tab: Int { added ? 1 : 0 }

    init(_ app: ClientApp, main: ClientMain, avatars: ClientAvatars, media: ClientMedia) throws {
        (self.app, self.main, engine, labels) = (app, main, main.engine, main.labels)
        let account = main.account
        reactions = ClientNewsReactions(engine: engine, media: media)
        sample = app.sample ? account.postbox : nil
        hidden = HiddenChatsStorage.settings(postbox: account.postbox, userId: account.peerId, accountManager: app.session.manager)
            |> map { Set($0.peerIds) } |> distinctUntilChanged
        var perform: (String, [Value]) -> Void = { _, _ in }
        screen = try app.screen("news.reader", background: "background") { [rows, matches, pill] libraries in
            libraries.implementSource("newsList.rows") { args, _, emit in rows[args.first?.asInt == 1 ? 1 : 0].attach(emit) }
            libraries.implementSource("newsHome.readerMatches") { _, _, emit in matches.attach(emit) }
            libraries.implementSource("newsList.pill") { _, _, emit in pill.attach(emit) }
            let defaults: [String: Value] = [
                "app.locale": ["language": .string(ClientLanguage.system.code)],
                "newsList.avatars": [],
                "newsList.chrome": ["top": 0, "bottom": 0, "blur": false, "jump": .null, "fades": [], "offset": 0],
                "newsList.edge": ["distance": 0, "previous": 0, "extent": 20, "canAnimate": false],
                "newsList.refresh": ["phase": "idle", "gap": 0, "at": 0]
            ]
            for (name, value) in defaults { libraries.implementSource(name) { _, _, emit in emit(value); return {} } }
            for name in ["newsHome.selectTab", "newsHome.setMode", "newsHome.search", "newsList.open", "newsList.openPeer",
                         "newsList.openTile", "newsList.menuPick", "newsList.rowAction", "newsList.openNewPosts", "ui.menu"] {
                libraries.implementAction(name) { args, _ in perform(name, args) }
            }
        }
        record = try ClientNewsRecord(app: app, screen: screen, labels: labels, avatars: avatars, media: media)
        perform = { [weak self] in self?.handle($0, $1) }
        screen.resized = { [weak self] size in
            guard let self else { return }
            self.height = max(120, size.height - 120)
            self.width = max(1, min(640, size.width - 40) - 4)
            self.render()
        }
        screen.settled = { [weak self] in self?.settle() ?? false }
        if app.sample {
            update(added: false)
        } else {
            settings.set((combineLatest(engine.feed.settings(), app.presence.changes) |> deliverOnMainQueue).start(next: { [weak self] settings, active in
                guard let self else { return }
                let changed = self.active != active && self.started
                self.active = active
                self.update(added: settings?.openAdded)
                guard changed, self.visible, self.started, self.query.isEmpty else { return }
                if active {
                    if self.added { self.subscriptions?.revalidate() } else { self.checkForYou() }
                } else if !self.added, !self.posts.isEmpty {
                    self.recommended?.noteShown(at: Date().timeIntervalSince1970)
                }
            }))
        }
    }

    deinit {
        settings.dispose()
        opening.dispose()
        content.dispose()
        replacement.dispose()
    }

    private func update(added: Bool?) {
        let first = !started
        started = true
        if let added, !selected {
            selected = true
            if first || self.added != added { select(added: added, query: query) }
        } else if first {
            select(added: self.added, query: query)
        }
        if first, sample == nil { _ = engine.feed.refreshSettings().startStandalone() }
    }

    func clearSearch() -> Bool {
        guard visible, started, !query.isEmpty else { return false }
        screen.send("clearReaderQuery")
        select(added: added)
        return true
    }

    func pause() {
        visible = false
        if started { stopReading() }
    }

    func resume() {
        guard !visible else { return }
        visible = true
        if started { select(added: added, query: query) }
    }

    private func stopReading() {
        opening.set(nil)
        content.set(nil)
        if !added, query.isEmpty, !posts.isEmpty { recommended?.noteShown(at: Date().timeIntervalSince1970) }
        focused = nil
        target = nil
        reactionAccess = .init()
        loadingAfter = nil
        addedTop = AddedTop()
        offer = false
        newPosts(false)
        page = nil
        posts.removeAll()
        rows[tab].send([])
        matches.send(.null)
    }

    private func handle(_ action: String, _ args: [Value]) {
        guard visible, started else { return }
        switch action {
        case "ui.menu":
            if args.count == 2, args[0].asString == "postMenu", let items = args[1].asList { menu(items) }
        case "newsHome.selectTab":
            guard let index = args.first?.asInt, (0...1).contains(index), query.isEmpty else { return }
            if index != tab {
                selected = true
                select(added: index == 1)
                if sample == nil { _ = engine.feed.setSelectedTab(openAdded: added).startStandalone() }
            }
        case "newsHome.setMode":
            target = readingAnchor()
            expanded = args.first?.asInt == 1
            render()
        case "newsHome.search":
            let text = args.first?.asString ?? ""
            if text != query { select(added: added, query: text) }
        case "newsList.openNewPosts":
            guard args.first?.asInt == tab, query.isEmpty else { return }
            if added {
                subscriptions?.jumpToNewest { [weak self] success in self?.jump(success, added: true) }
            } else {
                replaceForYou()
            }
        case "newsList.rowAction":
            guard page?.failed == true else { return }
            if !query.isEmpty || sample != nil { select(added: added, query: query) }
            else if page?.retryOlder == true { subscriptions?.loadOlder() }
            else if added { subscriptions?.reload() }
            else { recommended?.loadMore() }
        default:
            guard let key = args.first?.asInt, let post = posts.first(where: { keys[$0.key] == key }) else { return }
            switch action {
            case "newsList.open":
                target = (key, 0)
                expanded = true
                screen.show(["mode": 1])
                render()
            case "newsList.menuPick":
                guard args.count > 1, let choice = args[1].asString else { return }
                if choice == "showMenu" {
                    focused = key
                    screen.send("postMenuShow", [["key": .int(key), "expanded": .bool(expanded), "reader": .bool(expanded),
                                                  "protected": .bool(post.messages.contains(where: ClientMedia.restricted)),
                                                  "joined": .bool(post.channel.participationStatus == .member), "locked": true]])
                } else if choice == "openChannel" {
                    open(post.target)
                } else if choice.hasPrefix("react:"), expanded {
                    reactionAccess.state(post.body, media: reactions.media, menu: true).toggle(String(choice.dropFirst(6)))
                } else if choice.hasPrefix("link:") {
                    let link = String(choice.dropFirst(5))
                    if !link.hasPrefix(ClientLink.command) { main.visit(link) }
                } else if choice.hasPrefix("file:"), let index = Int(choice.dropFirst(5)) {
                    let files = record.items(post).filter(\.isCard)
                    if files.indices.contains(index) { main.press(files[index]) }
                }
            case "newsList.openPeer":
                open(post.target)
            case "newsList.openTile":
                let gallery = record.items(post).filter { $0.kind == .photo || $0.kind == .video }
                if args.count == 2, let index = args[1].asInt, gallery.indices.contains(index), let id = gallery[index].message { open(id) }
            default: break
            }
        }
    }

    private func newPosts(_ show: Bool) {
        pill.send(["unreadAbove": show ? 0 : .null, "phase": "idle", "animated": true])
    }

    private func jump(_ success: Bool, added: Bool) {
        guard visible, started, self.added == added, query.isEmpty else { return }
        guard success else {
            if !added { offer = true; newPosts(true) }
            return
        }
        offer = false
        toTop = true
        addedTop = AddedTop()
        newPosts(false)
    }

    private func open(_ id: MessageId) {
        main.open(PeerAndThreadId(peerId: id.peerId, threadId: nil), message: id)
    }

    private func menu(_ options: [Value]) {
        guard let key = focused, let post = posts.first(where: { keys[$0.key] == key }) else { return }
        var items = ClientMenus.kept(options, ["openChannel"])
        let state = reactionAccess.state(post.body, media: reactions.media, menu: true)
        let choices = state.allowed.compactMap { chip -> Value? in
            guard let fields = chip.fields, let id = fields["id"]?.asString else { return nil }
            var item: [String: Value] = ["id": [.string("react:" + id), .int(key)], "checked": fields["chosen"] ?? false]
            if let source = fields["file"]?.asString {
                item["drawable"] = ["hosted": true, "source": .string(source), "width": 18, "height": 18]
            }
            item["title"] = .string(fields["emoji"]?.asString ?? labels.text("InstalledStickers.CustomEmoji"))
            return .record(LoomRecord(item))
        }
        if expanded, !choices.isEmpty {
            items.append(["title": .string(labels.text("Reaction.Settings.Title")), "items": .list(choices)])
        }
        app.choose(items) { [weak self] choice in
            guard let self, self.visible, self.focused == key,
                  self.posts.contains(where: { self.keys[$0.key] == key && $0.target == post.target }) else { return }
            self.screen.send("postMenu", [choice])
        }
    }

    static func refresh(_ feed: ForYouFeedContext, connection: Signal<ConnectionStatus, NoError>, completion: @escaping (Bool) -> Void) -> Disposable {
        let timer = (connection |> map { status -> Bool in
            if case .online = status { return true }
            return false
        } |> distinctUntilChanged |> mapToSignal { online in
            Signal<Void, NoError>.single(()) |> delay(online ? 30 : 5, queue: .mainQueue())
        } |> take(1)).start(next: { [weak feed] in feed?.cancelReplacingRefresh() })
        feed.refreshReplacing { result in
            timer.dispose()
            completion(result == .replaced)
        }
        return timer
    }

    private func replaceForYou() {
        guard let feed = recommended, !feed.currentState.isRefreshing else { return }
        replacement.set(Self.refresh(feed, connection: engine.account.network.connectionStatus) { [weak self] in self?.jump($0, added: false) })
    }

    private func checkForYou() {
        guard active, let feed = recommended else { return }
        let state = feed.currentState
        guard state.didLoadSnapshot, !state.isRefreshing, !state.isLoadingMore else { return }
        guard state.items.contains(where: { if case .post = $0 { return true } else { return false } }) else {
            if !state.isExhausted, !state.hasError { feed.loadMore() }
            return
        }
        switch NewsForYouOpening.action(lastShown: state.lastShownTime, now: Date().timeIntervalSince1970, returning: false) {
        case .replace: replaceForYou()
        case .offer: offer = true; newPosts(true)
        case .keep: break
        }
    }

    private func pages() -> Signal<Page, NoError> {
        if let sample {
            var query = ClientSearchQuery()
            query.source = "channels"
            let term = self.query
            return ClientSample.search(sample, query, after: nil) |> map { result in
                let entries = result.messages.filter { term.isEmpty || $0.text.localizedCaseInsensitiveContains(term) }.map { message in
                    EngineFeedEntry(position: EngineFeedPosition(date: message.timestamp, peerId: message.id.peerId, id: message.id.id),
                                    messageIds: [message.id], groupingKey: message.groupingKey)
                }
                return Page(entries: entries, loading: false, failed: false, more: false)
            }
        }
        if !query.isEmpty {
            return Signal<String, NoError>.single(query) |> delay(0.25, queue: .mainQueue())
                |> mapToSignal { [engine] in engine.feed.searchForYouPosts(query: $0, limit: 50) }
                |> map { Page(entries: $0 ?? [], loading: false, failed: $0 == nil, more: false) }
        }
        if added {
            subscriptions?.revalidate()
            let feed = subscriptions ?? engine.feed.addedFeedContext(filterId: 0, requestsHeld: false)
            subscriptions = feed
            var older = OlderPage()
            return feed.state |> map { state in
                let retry = older.needsRetry(after: state.entries.last?.position, window: state.windowGeneration, loading: state.isLoadingOlder, more: state.hasOlder)
                return Page(entries: state.entries, loading: state.isLoadingInitial || state.isLoadingNewer || state.isLoadingOlder,
                            failed: state.hasError || retry, more: state.hasOlder, newer: state.hasNewer, retryOlder: retry)
            }
        }
        let feed = recommended ?? engine.feed.forYouFeedContext(requestsHeld: false)
        recommended = feed
        let snapshot = feed.state |> filter { $0.didLoadSnapshot } |> take(1) |> deliverOnMainQueue
        opening.set(snapshot.start(next: { [weak self] _ in self?.checkForYou() }))
        return feed.state |> map { state in
            let entries = state.items.compactMap { item -> EngineFeedEntry? in
                if case let .post(entry) = item { return entry }
                return nil
            }
            return Page(entries: entries, loading: !state.didLoadSnapshot || state.isRefreshing || state.isLoadingMore,
                        failed: state.hasError, more: !state.isExhausted)
        }
    }

    private func select(added: Bool, query: String = "") {
        let switched = added != self.added
        let changingSearch = query != self.query
        toTop = changingSearch || switched
        stopReading()
        self.added = added
        self.query = query
        guard visible else { return }
        if changingSearch { screen.show(["tabChoice": .null, "tabSent": .null, "swipeX": 0]) }
        screen.show(["feed": query.isEmpty ? .int(tab) : 2])
        screen.send("showFeedPage", [.int(tab), .bool(switched)])
        rows[tab].send(.list([notice("VoiceOver.Common.Loading")]))
        let resolved = pages() |> mapToSignal { [engine, hidden, reactions, isSample = sample != nil] page -> Signal<(Page, [Post], ClientNewsReactions.Access), NoError> in
            let ids = page.entries.flatMap(\.messageIds)
            guard !ids.isEmpty else { return .single((page, [], .init())) }
            let messages = newsFeedMessages(engine: engine, ids: ids)
            let settings = engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ContentSettings())
            let permissions: Signal<ClientNewsReactions.Access, NoError> = isSample ? .single(.init()) : reactions.observe(Set(ids.map(\.peerId)))
            return combineLatest(messages, hidden, settings, permissions) |> map { messages, hidden, settings, permissions in
                (page, Post.resolve(page.entries, in: messages, hidden: hidden, settings: settings), permissions)
            }
        }
        content.set((resolved |> deliverOnMainQueue).start(next: { [weak self] page, posts, permissions in
            guard let self, self.visible, self.started, self.added == added, self.query == query else { return }
            self.page = page
            self.posts = posts
            self.reactionAccess = permissions
            let current = Set(posts.map(\.key))
            self.keys = self.keys.filter { current.contains($0.key) }
            for post in posts where self.keys[post.key] == nil {
                self.keys[post.key] = self.nextKey
                self.nextKey += 1
            }
            if let key = self.focused, !self.keys.values.contains(key) { self.focused = nil }
            self.newPosts(query.isEmpty && (page.newer || self.offer))
            if !query.isEmpty {
                self.matches.send([.string(query), page.failed ? .null : .int(posts.count)])
            }
            self.render()
        }))
    }

    private func notice(_ name: String, retry: Bool = false) -> Value {
        let message: Value = ["text": .string(labels.text(name)), "inset": 20, "minimum": retry ? .null : 0,
                              "actionTitle": retry ? .string(labels.text("News.Controller.Retry")) : .null]
        return ["kind": "empty", "key": -1, "height": .double(Double(height)), "message": message]
    }

    private func render() {
        guard visible, started, let page else { return }
        var values = posts.compactMap { post -> Value? in
            guard let key = keys[post.key] else { return nil }
            let chips = expanded ? reactionAccess.state(post.body, media: reactions.media).record() : .null
            return record.row(post, key: key, width: width, expanded: expanded, reactions: chips)
        }
        if query.isEmpty {
            if page.failed {
                values.append(notice("News.Controller.LoadFailed", retry: true))
            } else if values.isEmpty {
                let empty = added ? "News.Controller.NoChannelPosts" : "News.Controller.NoRecommendedPosts"
                values.append(notice(page.loading ? "VoiceOver.Common.Loading" : empty))
            }
        }
        rows[tab].send(.list(values))
        screen.show(["now": .int(Int(Date().timeIntervalSince1970))])
    }

    private var feedList: Element? {
        var list: Element?
        screen.root.forEachDescendant { if $0.style.id == "feed\(tab)" { list = $0 } }
        return list
    }

    private var currentRows: [Value] {
        screen.value(added ? "rows1" : "rows").asList ?? []
    }

    private func rowHeight(_ row: Value) -> CGFloat {
        CGFloat(row.fields?["height"]?.asDouble ?? 0).rounded(.up)
    }

    private func readingAnchor() -> (key: Int, top: CGFloat)? {
        guard let list = feedList, list.scrollOffset.y > 0.5 else { return nil }
        let offset = list.scrollOffset.y
        let line = min(list.frame.height / 3, offset)
        var top = -offset
        for row in currentRows {
            let bottom = top + rowHeight(row)
            if bottom > line, row.fields?["kind"] == "post", let key = row.fields?["key"]?.asInt {
                return (key, max(0, top))
            }
            top = bottom
        }
        return nil
    }

    private func settle() -> Bool {
        guard visible, started, let page, let list = feedList else { return false }
        if toTop, !posts.isEmpty {
            toTop = false
            list.scrollOffset.y = 0
            list.sticksToBottom = false
            return true
        }
        let atTop = list.scrollOffset.y <= 0.5
        let first = page.entries.first?.position
        let anchor = addedTop.restore(first, atTop: atTop)
        if let key = target?.key ?? anchor {
            let top = target?.top ?? 0
            target = nil
            let values = currentRows
            let above = values.prefix { $0.fields?["key"]?.asInt != key }
            if above.count < values.count {
                let y = above.reduce(CGFloat.zero) { $0 + rowHeight($1) }
                list.scrollOffset.y = min(max(0, y - top), list.maxScrollOffset)
                list.sticksToBottom = false
                return true
            }
        }
        guard !page.loading, !page.failed else { return false }
        if added, page.newer, atTop, addedTop.load(first, key: posts.first.flatMap({ keys[$0.key] })) {
            subscriptions?.loadNewer()
        } else if page.more, list.maxScrollOffset - list.scrollOffset.y < 500,
           let last = page.entries.last?.position, loadingAfter != last {
            loadingAfter = last
            if added { subscriptions?.loadOlder() } else { recommended?.loadMore() }
        }
        return false
    }
}

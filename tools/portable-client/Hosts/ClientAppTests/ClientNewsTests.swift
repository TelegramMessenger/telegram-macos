@testable import ClientApp
import ClientSession
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientNewsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        prepareNewsText()
    }

    private func entry(_ messages: [Message], group: Int64? = nil) -> EngineFeedEntry {
        let last = messages[messages.count - 1].id
        return EngineFeedEntry(position: EngineFeedPosition(date: 99, peerId: last.peerId, id: last.id), messageIds: messages.map(\.id), groupingKey: group)
    }

    private func resolve(_ entries: [EngineFeedEntry], _ messages: [Message], _ peers: [Peer], hidden: Set<PeerId> = [], settings: ContentSettings = .default) -> [ClientNews.Post] {
        let resolved = NewsResolvedMessages(ids: entries.flatMap(\.messageIds), messages: Dictionary(uniqueKeysWithValues: messages.map { ($0.id, $0) }),
                                            peers: Dictionary(uniqueKeysWithValues: peers.map { ($0.id, $0) }))
        return ClientNews.Post.resolve(entries, in: resolved, hidden: hidden, settings: settings)
    }

    func testOfflineForYouRefreshKeepsTheFeedAndAllowsRetry() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let feed = TelegramEngine(account: sample.account).feed.forYouFeedContext(requestsHeld: true)
        try sample.settle("For You snapshot") { feed.currentState.didLoadSnapshot }
        let kept = expectation(description: "offline replacement cancelled")
        let timer = ClientNews.refresh(feed, connection: .single(.waitingForNetwork)) { replaced in
            XCTAssertFalse(replaced)
            kept.fulfill()
        }
        defer { timer.dispose() }
        wait(for: [kept], timeout: 10)
        XCTAssertFalse(feed.currentState.isRefreshing)
        XCTAssertTrue(feed.currentState.acceptsLoadMoreBesidesRefresh)
    }

    func testAddedLoadsOncePerEdgeAndKeepsThePreviousPostAfterAPrepend() {
        let channel = SamplePeers.channel(7)
        let first = EngineFeedPosition(date: 99, peerId: channel.id, id: 2)
        let newer = EngineFeedPosition(date: 100, peerId: channel.id, id: 3)
        var top = ClientNews.AddedTop()
        XCTAssertFalse(top.load(nil, key: nil))
        XCTAssertTrue(top.load(first, key: 12))
        XCTAssertNil(top.restore(first, atTop: true))
        XCTAssertFalse(top.load(first, key: 13))
        XCTAssertEqual(top.restore(newer, atTop: true), 12)
        XCTAssertNil(top.restore(newer, atTop: true))
        XCTAssertTrue(top.load(first, key: 12))
        XCTAssertNil(top.restore(newer, atTop: false))
        XCTAssertNil(top.restore(newer, atTop: true))
        XCTAssertTrue(top.load(first, key: 12))
    }

    func testOnlyEligibleAccountsHaveANewsEntry() {
        var config = AppConfiguration.defaultValue
        config.data = .dictionary([newsFeedAppConfigurationKey: .string("premium")])
        XCTAssertFalse(isNewsFeedEnabled(appConfiguration: config, isPremium: false, apiIsAvailable: true))
        XCTAssertTrue(isNewsFeedEnabled(appConfiguration: config, isPremium: true, apiIsAvailable: true))
        XCTAssertFalse(isNewsFeedEnabled(appConfiguration: config, isPremium: true, apiIsAvailable: false))
    }

    func testAddedRetriesOnlyWhenTheSameWindowDidNotAdvance() {
        let channel = SamplePeers.channel(7)
        let first = EngineFeedPosition(date: 99, peerId: channel.id, id: 2)
        let next = EngineFeedPosition(date: 98, peerId: channel.id, id: 1)
        var page = ClientNews.OlderPage()
        XCTAssertFalse(page.needsRetry(after: first, window: 0, loading: false, more: true))
        XCTAssertFalse(page.needsRetry(after: first, window: 0, loading: true, more: true))
        XCTAssertTrue(page.needsRetry(after: first, window: 0, loading: false, more: true))
        XCTAssertTrue(page.needsRetry(after: first, window: 0, loading: false, more: true))
        XCTAssertFalse(page.needsRetry(after: first, window: 0, loading: true, more: true))
        XCTAssertFalse(page.needsRetry(after: next, window: 0, loading: false, more: true))
        XCTAssertFalse(page.needsRetry(after: next, window: 0, loading: true, more: true))
        XCTAssertFalse(page.needsRetry(after: next, window: 1, loading: false, more: true))
        XCTAssertFalse(page.needsRetry(after: next, window: 1, loading: true, more: true))
        XCTAssertFalse(page.needsRetry(after: next, window: 1, loading: false, more: false))
    }

    func testAlbumKeepsOneRowInFeedOrderAndOpensItsFirstMessage() {
        let channel = SamplePeers.channel(7)
        let first = SamplePeers.service(.historyCleared, in: channel, by: channel).withUpdatedMedia([])
        let caption = first.withUpdatedId(id: MessageId(peerId: channel.id, namespace: first.id.namespace, id: 2)).withUpdatedText("Clouds")
        let older = first.withUpdatedId(id: MessageId(peerId: channel.id, namespace: first.id.namespace, id: 3)).withUpdatedText("Earlier")
        let album = entry([first, caption], group: 18)
        let posts = resolve([album, entry([older]), album], [older, first, caption], [channel])
        XCTAssertEqual(posts.map(\.target), [first.id, older.id])
        XCTAssertEqual(posts.map(\.body.text), ["Clouds", "Earlier"])
        XCTAssertEqual(posts.first?.body.id, caption.id)
        XCTAssertEqual(posts.first?.date, album.position.date)
        XCTAssertEqual(resolve([album], [caption], [channel]).first?.key, posts.first?.key)
    }

    func testSensitiveCaptionDoesNotLeakThroughAnAlbumPreview() {
        let channel = SamplePeers.channel(7)
        let first = SamplePeers.service(.historyCleared, in: channel, by: channel).withUpdatedMedia([])
        let rule = RestrictionRule(platform: "all", reason: "sensitive", text: "Sensitive")
        let caption = first.withUpdatedId(id: MessageId(peerId: channel.id, namespace: first.id.namespace, id: 2))
            .withUpdatedText("Hidden caption").withUpdatedAttributes([RestrictedContentMessageAttribute(rules: [rule])])
        let settings = ContentSettings(ignoreContentRestrictionReasons: ["sensitive"], addContentRestrictionReasons: [])
        let album = entry([first, caption], group: 18)
        XCTAssertTrue(resolve([album], [first, caption], [channel], settings: settings).isEmpty)
    }

    func testMissingHiddenRestrictedAndServicePostsHaveNoTargets() {
        let channel = SamplePeers.channel(7)
        let service = SamplePeers.service(.historyCleared, in: channel, by: channel)
        let post = service.withUpdatedMedia([]).withUpdatedText("Post")
        let group = ClientSampleChannels.club
        let chat = SamplePeers.service(.historyCleared, in: group, by: group).withUpdatedMedia([])
        let rule = RestrictionRule(platform: "all", reason: "restricted", text: "Unavailable")
        let blocked = post.withUpdatedAttributes([RestrictedContentMessageAttribute(rules: [rule])])
        XCTAssertTrue(resolve([entry([service])], [service], [channel]).isEmpty)
        XCTAssertTrue(resolve([entry([chat])], [chat], [group]).isEmpty)
        XCTAssertTrue(resolve([entry([post])], [], [channel]).isEmpty)
        XCTAssertTrue(resolve([entry([post])], [post], []).isEmpty)
        XCTAssertTrue(resolve([entry([post])], [post], [channel], hidden: [channel.id]).isEmpty)
        XCTAssertTrue(resolve([entry([blocked])], [blocked], [channel]).isEmpty)
        let allowed = ContentSettings(ignoreContentRestrictionReasons: ["restricted"], addContentRestrictionReasons: [])
        XCTAssertEqual(resolve([entry([blocked])], [blocked], [channel], settings: allowed).first?.target, post.id)
    }

    func testOnlyPublicOrNewsSubscriptionsCanBeReadAfterLeaving() {
        let info = TelegramChannelInfo.broadcast(TelegramChannelBroadcastInfo(flags: []))
        let left = ClientSample.channel(8, "Private", info, status: .left)
        let post = SamplePeers.service(.historyCleared, in: left, by: left).withUpdatedMedia([]).withUpdatedText("Post")
        let feed = [entry([post])]
        XCTAssertTrue(resolve(feed, [post], [left]).isEmpty)
        let subscription = ClientSample.channel(8, "Subscription", info, status: .left, flags: [.isInNews])
        XCTAssertEqual(resolve(feed, [post], [subscription]).first?.target, post.id)
        let visible = left.withUpdatedAddressName("public_example")
        XCTAssertEqual(resolve(feed, [post], [visible]).first?.target, post.id)
        let banned = ClientSample.channel(8, "Public", info, status: .kicked).withUpdatedAddressName("public_example")
        XCTAssertTrue(resolve(feed, [post], [banned]).isEmpty)
    }

    func testHidingAChannelInvalidatesItsOldPostButtons() throws {
        let run = try SampleApp(self, opensSettings: false)
        try run.tap("tabs.item.news")
        let news = try XCTUnwrap(run.app.screens["news"])
        let manager = run.app.session.manager
        func setHidden(_ peers: [PeerId]) {
            let item = HiddenChatsAccountEntry(userId: run.account.peerId.toInt64(), settings: HiddenChatsSettings(peerIds: peers))
            let data = HiddenChatsSharedData(entries: [item])
            _ = first(manager.transaction { $0.updateSharedData(HiddenChatsStorage.key) { _ in PreferencesEntry(data) } })
        }
        let key = try waitForPost(run, news)
        setHidden([ClientSampleChannels.diary.id])
        try run.settle("hidden") { self.posts(news).isEmpty }
        news.send("newsPeer", [key])
        run.draw(3)
        XCTAssertNil(run.app.screens["history"])
        setHidden([])
        _ = try waitForPost(run, news)
        news.send("newsPeer", [key])
        run.draw(3)
        XCTAssertNil(run.app.screens["history"])
    }

    private func posts(_ reader: Screen) -> [Value] {
        let slot = reader.value("feedPage").asInt == 1 ? "rows1" : "rows"
        return (reader.value(slot).asList ?? []).filter { $0.fields?["kind"] == "post" }
    }

    private func waitForPost(_ run: SampleApp, _ reader: Screen) throws -> Value {
        try run.settle("posts") { !self.posts(reader).isEmpty }
        return try XCTUnwrap(posts(reader).first?.fields?["key"])
    }

    func testSwitchingAccountsDropsThePreviousFeedAndItsPostTargets() throws {
        let run = try SampleApp(self)
        try run.tap("addAccount")
        try run.settle("new account") { run.shows("tabs.item.news") && run.app.screens["chats"] != nil }
        let oldTabs = try XCTUnwrap(run.app.screens["tabs"])
        try run.tap("tabs.item.news")
        let news = try XCTUnwrap(run.app.screens["news"])
        let post = try waitForPost(run, news)
        run.app.session.switchToAccount(run.account.id)
        try run.settle("chats") { run.shows("tabs.item.news") && run.shows("chats") && run.app.screens["news"] == nil }
        news.send("newsPeer", [post])
        oldTabs.send("tabSelect", [1, false])
        run.draw(3)
        XCTAssertNil(run.app.screens["history"])
        XCTAssertNil(run.app.screens["news"])
        try run.tap("tabs.item.news")
        let next = try XCTUnwrap(run.app.screens["news"])
        _ = try waitForPost(run, next)
        XCTAssertFalse(next === news)
    }

    func testOpeningAPostDoesNotPickAForwardingDestination() throws {
        let run = try SampleApp(self, opensSettings: false)
        let window = try XCTUnwrap(run.app.window)
        try run.settle("chats") { run.shows("tabs.item.news") && run.app.screens["chats"] != nil }
        let chats = try XCTUnwrap(run.app.screens["chats"])
        let row = Value.string("chat-\(SamplePeers.id(7, Namespaces.Peer.CloudGroup).toInt64())")
        XCTAssertTrue(chats.send("open", [row]))
        try run.settle("messages") { (run.app.screens["history"]?.count("rows") ?? 0) > 1 }
        let history = try XCTUnwrap(run.app.screens["history"])
        let source = try XCTUnwrap(history.value("rows").asList?.last?.fields?["k"])
        XCTAssertEqual(history.emitted?("drawnRow", [source, "menu"]), true)
        try run.tap("Forward")
        try run.settle("forward") { window.value("forwarding") != "" }
        let preview = window.value("forwarding")
        try run.tap("tabs.item.news")
        let news = try XCTUnwrap(run.app.screens["news"])
        let key = try waitForPost(run, news)
        try run.tap("news_post_block_\(key.asInt ?? -1)")
        run.draw(3)
        XCTAssertTrue(run.shows("readerTabs"))
        XCTAssertEqual(window.value("forwarding"), preview)
        try closeWithEscape(run)
        XCTAssertEqual(window.value("forwarding"), preview)
        try run.tap("tabs.item.news")
        let current = try waitForPost(run, news)
        let link = "link:" + ClientLink.peer + String(ClientSampleChannels.diary.id.toInt64())
        news.send("postMenu", [[.string(link), current]])
        try run.settle("channel from link") { window.value("chat").fields?["title"] == "Cloud Diary" }
        XCTAssertEqual(window.value("forwarding"), preview)
        try run.tap("tabs.item.news")
        _ = try waitForPost(run, news)
        XCTAssertTrue(chats.send("open", [row]))
        try run.settle("destination") { window.value("forwarding") == "" && window.value("quote").fields?["forward"] == true }
    }

    func testOpeningAChannelFromNewsKeepsSharedTextForTheChosenChat() throws {
        let run = try SampleApp(self, opensSettings: false)
        let window = try XCTUnwrap(run.app.window)
        run.app.visit("tg://msg_url?url=https%3A%2F%2Fexample.org")
        try run.settle("shared text") { window.value("sharing") == "https://example.org" }
        try run.tap("tabs.item.news")
        let reader = try XCTUnwrap(run.app.screens["news"])
        let key = try waitForPost(run, reader)
        reader.send("newsPeer", [key])
        try run.settle("source channel") { run.history?.peerId == ClientSampleChannels.diary.id }
        XCTAssertEqual(window.value("sharing"), "https://example.org")
        XCTAssertEqual(window.value("draft"), "")
        try run.tap("tabs.item.news")
        let recipient = PeerAndThreadId(peerId: SamplePeers.id(3), threadId: nil)
        try run.tap(recipient.row)
        try run.settle("recipient draft") { run.history?.place == recipient && window.value("draft") == "https://example.org" }
        XCTAssertEqual(window.value("sharing"), "")
        XCTAssertNil(run.app.screens["news"])
    }

    func testAProfileLinkOpensOverNews() throws {
        let run = try SampleApp(self, opensSettings: false)
        try run.tap("tabs.item.news")
        try run.settle("reader") { run.shows("readerTabs") }
        run.app.visit("https://t.me/mira?profile")
        try run.settle("profile") { run.title == "Info" && run.shows("page") && run.app.screens["news"] == nil }
    }

    func testLeavingNewsRestoresTheOpenChatProfile() throws {
        let run = try SampleApp(self, opensSettings: false)
        try run.chat("Mira Lindqvist")
        try run.settle("chat header") { run.shows("chat-info") }
        try run.open("chat-info", "Info")
        let profile = try XCTUnwrap(run.app.screens["page"])
        try run.tap("tabs.item.news")
        try run.settle("reader above the profile") { run.shows("readerTabs") && !run.shows("page") }
        try escape(run)
        try run.settle("profile") { run.shows("page-close") && !run.shows("readerTabs") }
        XCTAssertTrue(run.app.screens["page"] === profile)
        try escape(run)
        try run.settle("the same chat") { run.shows("chat-info") && run.history?.peerId == SamplePeers.id(2) }
    }

    func testTabSelectionFollowsNewsAndBackNavigation() throws {
        let run = try SampleApp(self, opensSettings: false)
        run.size = CGSize(width: 740, height: 640)
        try run.settle("tabs") { run.shows("tabs.item.news") }
        let bar = try XCTUnwrap(run.app.screens["tabs"])
        func selected(_ key: String) -> Bool {
            guard let index = bar.value("group").fields?["selected"]?.asInt, let items = bar.value("tabs").asList, items.indices.contains(index) else { return false }
            return items[index].fields?["key"]?.asString == key
        }
        try run.settle("chats selected") { selected("chats") }
        try run.tap("tabs.item.contacts")
        try run.settle("contacts selected") { selected("contacts") && run.shows("contacts-close") }
        try run.tap("tabs.item.news")
        try run.settle("news selected") { selected("news") && run.shows("readerTabs") }
        try escape(run)
        try run.settle("back to contacts") { selected("contacts") && run.shows("contacts-close") && run.app.screens["news"] == nil }
        try escape(run)
        try run.settle("back to chats") { selected("chats") && run.shows("chats") }
        try run.tap("tabs.item.news")
        try run.settle("reader") { selected("news") && run.shows("readerTabs") }
        try run.tap("tabs.item.settings")
        try run.settle("settings selected") { selected("settings") && run.app.screens["news"] == nil }
        try escape(run)
        try run.settle("back to news") { selected("news") && run.shows("readerTabs") }
    }

    func testARequestToSwitchTabsBehindAMenuDoesNotChangeTheSelectedTab() throws {
        let run = try SampleApp(self, opensSettings: false)
        try run.settle("tabs") { run.shows("tabs.item.news") }
        let bar = try XCTUnwrap(run.app.screens["tabs"])
        let selected = try XCTUnwrap(bar.value("group").fields?["selected"]?.asInt)
        func pressNews() throws {
            let item = try XCTUnwrap(bar.accessNodes().first { $0.element.style.id == "tabs.item.news" })
            bar.perform(item, .press, value: .nan, text: "")
        }
        run.app.choose([["id": "pin", "title": "Pin"]]) { _ in }
        try run.settle("menu") { run.shows("menu-outside") }
        try pressNews()
        try escape(run)
        try run.settle("menu closed") { !run.shows("menu-outside") }
        XCTAssertNil(run.app.screens["news"])
        XCTAssertEqual(bar.value("group").fields?["selected"]?.asInt, selected)
        try pressNews()
        try run.settle("reader") { run.shows("readerTabs") }
    }

    func testNewsAccessibilityAndPlacementBesideTheChatList() throws {
        let run = try SampleApp(self, opensSettings: false)
        try run.settle("sidebar") { run.shows("tabs.item.news") }
        let window = try XCTUnwrap(run.app.window)
        let tabs = try XCTUnwrap(run.app.screens["tabs"])
        let button = try XCTUnwrap(tabs.accessNodes().first { $0.element.style.id == "tabs.item.news" })
        XCTAssertEqual(button.role, .radioButton)
        XCTAssertEqual(button.label, run.app.strings.localized("MainViewController.News"))
        XCTAssertTrue(button.allowed.contains(.press))
        tabs.perform(button, .press, value: .nan, text: "")
        try run.settle("reader") { run.shows("readerMode") && run.shows("readerTabs") }
        let news = try XCTUnwrap(run.app.screens["news"])
        let key = try waitForPost(run, news)
        let id = "news_post_block_\(key.asInt ?? -1)"
        try run.settle("first visible post") { run.shows(id) }
        let chip = "news_reaction_\(key.asInt ?? -1)_b:👍"
        XCTAssertTrue(run.shows(chip))
        let reaction = try XCTUnwrap(news.accessNodes().first { $0.element.style.id == chip })
        XCTAssertTrue(reaction.label.hasPrefix("👍 12"))
        XCTAssertEqual(reaction.role, .text)
        XCTAssertTrue(run.shows("chats"))
        XCTAssertTrue(run.shows("readerSearch"))
        XCTAssertFalse(run.shows("news-refresh"))
        var chats = CGRect.zero, reader = CGRect.zero
        window.root.forEachDescendant { node in
            if node.style.id == "chats" { chats = node.frame }
            if node.style.id == "news" { reader = node.frame }
        }
        XCTAssertGreaterThan(chats.width, 0)
        XCTAssertGreaterThan(reader.minX, 0)
        XCTAssertGreaterThan(reader.width, chats.width)
        let post = try XCTUnwrap(news.accessNodes().first { $0.element.style.id == id })
        XCTAssertEqual(post.label, "Cloud Diary")
        XCTAssertEqual(post.value, "Mostly stratus today")
        XCTAssertTrue(post.allowed.contains(.press))
        news.perform(post, .press, value: .nan, text: "")
        run.draw(3)
        XCTAssertNil(run.app.screens["history"])
        XCTAssertTrue(run.shows("readerTabs"))
    }

    func testReaderExpandsInPlaceScrollsSwitchesSectionsAndReturns() throws {
        let reportsLift = Screen.reportsLift
        Screen.reportsLift = true
        defer { Screen.reportsLift = reportsLift }
        let run = try SampleApp(self, opensSettings: false)
        run.size = CGSize(width: 960, height: 720)
        try run.tap("tabs.item.news")
        let news = try XCTUnwrap(run.app.screens["news"])
        let key = try waitForPost(run, news)
        XCTAssertEqual(news.value("feed"), 0)
        XCTAssertEqual(posts(news).first?.fields?["value"], "Mostly stratus today")
        XCTAssertTrue(posts(news).allSatisfy { $0.fields?["name"] == "Cloud Diary" && $0.fields?["reader"] == true })
        try run.tap("readerMode")
        try run.settle("compact posts") { self.posts(news).first?.fields?["mode"] == "compact" }
        try run.tap("news_post_block_\(key.asInt ?? -1)")
        try run.settle("reader post") { self.posts(news).first?.fields?["mode"] == "expanded" }
        XCTAssertNil(run.app.screens["history"])
        let center = CGPoint(x: 290, y: 280)
        news.scroll(center, dx: 0, dy: -230, precise: true)
        _ = news.lift()
        run.draw(3)
        XCTAssertGreaterThan(news.scroller?.scrollOffset.y ?? 0, 0)
        news.scroll(center, dx: -265, dy: 0, precise: true)
        XCTAssertTrue(news.lift())
        try run.settle("Added") { news.value("feed") == 1 && news.value("shownPage") == 1 && !self.posts(news).isEmpty }
        try closeWithEscape(run)
        try run.tap("tabs.item.news")
        try run.settle("return to Added") { news.value("feed") == 1 && !self.posts(news).isEmpty }
        run.draw(6)
        news.scroll(center, dx: 260, dy: 0, precise: true)
        XCTAssertTrue(news.lift())
        try run.settle("For You") { news.value("feed") == 0 && !self.posts(news).isEmpty }
        let first = try XCTUnwrap(posts(news).first?.fields?["key"])
        news.send("newsMenu", [first])
        try run.settle("post menu") { run.app.window?.value("menu").asList != nil }
        XCTAssertFalse(run.shows(run.app.strings.localized("News.PostRowItem.Collapse")))
        try run.pick(run.app.strings.localized("StoryList.Context.OpenChannel"))
        try run.settle("channel") { run.app.window?.value("chat").fields?["title"]?.asString == "Cloud Diary" }
        XCTAssertNil(run.app.screens["news"])
    }

    func testPressingTheSelectedNewsTabWithAccessibilityScrollsToTheTop() throws {
        let run = try SampleApp(self, opensSettings: false)
        run.size = CGSize(width: 960, height: 360)
        try run.tap("tabs.item.news")
        let news = try XCTUnwrap(run.app.screens["news"])
        _ = try waitForPost(run, news)
        let bar = try XCTUnwrap(run.app.screens["tabs"])
        news.scroll(CGPoint(x: 290, y: 180), dx: 0, dy: -170, precise: true)
        try run.settle("scrolled") { (run.element("feed0")?.scrollOffset.y ?? 0) > 0 }
        let button = try XCTUnwrap(bar.accessNodes().first { $0.element.style.id == "tabs.item.news" })
        bar.perform(button, .press, value: .nan, text: "")
        try run.settle("first post") { run.element("feed0")?.scrollOffset.y == 0 }
        XCTAssertTrue(run.app.screens["news"] === news)
    }

    func testSwitchingToCompactKeepsThePostReachedByScrolling() throws {
        let run = try SampleApp(self, opensSettings: false)
        run.size = CGSize(width: 960, height: 360)
        try run.tap("tabs.item.news")
        let news = try XCTUnwrap(run.app.screens["news"])
        let first = try waitForPost(run, news)
        try run.tap("readerMode")
        try run.settle("compact posts") { self.posts(news).first?.fields?["mode"] == "compact" }
        try run.tap("news_post_block_\(first.asInt ?? -1)")
        try run.settle("opened post") { self.posts(news).first?.fields?["mode"] == "expanded" }
        let second = try XCTUnwrap(posts(news).dropFirst().first?.fields?["key"]?.asInt)
        let id = "news_post_block_\(second)"
        let initial = try XCTUnwrap(run.area(id))
        news.scroll(CGPoint(x: 290, y: 180), dx: 0, dy: -170, precise: true)
        run.draw(3)
        let scrolled = try XCTUnwrap(run.area(id))
        XCTAssertLessThan(scrolled.minY, initial.minY)
        XCTAssertTrue(try XCTUnwrap(run.area("feed0")).intersects(scrolled))
        try run.tap("readerMode")
        try run.settle("compact at second post") { self.posts(news).first?.fields?["mode"] == "compact" }
        let list = try XCTUnwrap(run.element("feed0"))
        XCTAssertGreaterThan(list.maxScrollOffset, 0)
        XCTAssertGreaterThan(list.scrollOffset.y, 0)
        let compact = try XCTUnwrap(run.area(id))
        XCTAssertTrue(try XCTUnwrap(run.area("feed0")).intersects(compact))
    }

    func testChoosingARecipientInSearchOrContactsWhileReadingNewsUsesTheSharedText() throws {
        for search in [true, false] {
            let run = try SampleApp(self, opensSettings: false)
            let window = try XCTUnwrap(run.app.window)
            run.app.visit("tg://msg_url?url=https%3A%2F%2Fexample.org")
            try run.settle("shared text") { window.value("sharing") == "https://example.org" }
            try run.tap("tabs.item.news")
            _ = try waitForPost(run, XCTUnwrap(run.app.screens["news"]))
            let mira = SamplePeers.id(2)
            if search {
                try run.tap("search")
                try run.settle("search") { run.shows("search-tabs") }
                run.type("mira")
                try run.settle("search match") { run.texts().contains("Mira Lindqvist") }
                XCTAssertEqual(run.app.screens["search"]?.emitted?("open", [.string("peer.\(mira.toInt64())")]), true)
            } else {
                try run.tap("tabs.item.contacts")
                let id = String(mira.toInt64())
                try run.settle("contact") { run.shows(id) }
                try run.tap(id)
            }
            try run.settle(search ? "draft from search" : "draft from contacts") {
                run.history?.peerId == mira && window.value("draft") == "https://example.org" && window.value("sharing") == ""
            }
            XCTAssertNil(run.app.screens["news"])
        }
    }

    func testReaderSearchClearsWithoutLosingTheOriginalFeed() throws {
        let reportsLift = Screen.reportsLift
        Screen.reportsLift = true
        defer { Screen.reportsLift = reportsLift }
        let run = try SampleApp(self, opensSettings: false)
        try run.tap("tabs.item.news")
        let reader = try XCTUnwrap(run.app.screens["news"])
        _ = try waitForPost(run, reader)
        let count = posts(reader).count
        reader.send("readerQuery", ["stratus"])
        try run.settle("matches") { reader.value("searchStatus") == "posts" && !self.posts(reader).isEmpty }
        XCTAssertTrue(posts(reader).allSatisfy { $0.fields?["value"]?.asString?.lowercased().contains("stratus") == true })
        let center = CGPoint(x: 290, y: 280)
        reader.scroll(center, dx: -265, dy: 0, precise: true)
        XCTAssertTrue(reader.lift())
        run.draw(6)
        XCTAssertEqual(reader.value("feed"), 2)
        reader.send("readerQuery", ["not in any sample post"])
        try run.settle("empty") { reader.value("searchStatus") == "empty" && self.posts(reader).isEmpty }
        try escape(run)
        XCTAssertTrue(run.app.screens["news"] === reader)
        XCTAssertEqual(reader.value("requestedQuery"), "")
        XCTAssertEqual(reader.value("searchStatus"), "idle")
        try run.settle("cleared") { reader.value("feed") == 0 && self.posts(reader).count == count }
        XCTAssertEqual(reader.value("tabChoice"), .null)
        reader.scroll(center, dx: -265, dy: 0, precise: true)
        XCTAssertTrue(reader.lift())
        try run.settle("Added after search") { reader.value("feed") == 1 && reader.value("shownPage") == 1 }
    }

    private func escape(_ run: SampleApp) throws {
        let previous = Desktop.screen
        Desktop.screen = run.app.window
        defer { Desktop.screen = previous }
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: "escape"))), 0)
    }

    private func closeWithEscape(_ run: SampleApp) throws {
        try escape(run)
        try run.settle("back to chats") { run.shows("chats") && run.app.screens["news"] == nil }
    }
}

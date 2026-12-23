@testable import ClientApp
import ClientSession
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientNewsTests: XCTestCase {
    private func entry(_ messages: [Message], group: Int64? = nil) -> EngineFeedEntry {
        let last = messages[messages.count - 1].id
        return EngineFeedEntry(position: EngineFeedPosition(date: 99, peerId: last.peerId, id: last.id), messageIds: messages.map(\.id), groupingKey: group)
    }

    private func resolve(_ entries: [EngineFeedEntry], _ messages: [Message], _ peers: [Peer], hidden: Set<PeerId> = [], settings: ContentSettings = .default) -> [ClientNews.Post] {
        let resolved = NewsResolvedMessages(ids: entries.flatMap(\.messageIds), messages: Dictionary(uniqueKeysWithValues: messages.map { ($0.id, $0) }),
                                            peers: Dictionary(uniqueKeysWithValues: peers.map { ($0.id, $0) }))
        return ClientNews.Post.resolve(entries, in: resolved, hidden: hidden, settings: settings)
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
        try run.tap("news-open")
        let news = try XCTUnwrap(run.app.screens["news"])
        let manager = run.app.session.manager
        func setHidden(_ peers: [PeerId]) {
            let item = HiddenChatsAccountEntry(userId: run.account.peerId.toInt64(), settings: HiddenChatsSettings(peerIds: peers))
            let data = HiddenChatsSharedData(entries: [item])
            _ = first(manager.transaction { $0.updateSharedData(HiddenChatsStorage.key) { _ in PreferencesEntry(data) } })
        }
        try run.settle("posts") { news.value("posts").asList?.isEmpty == false }
        let key = try XCTUnwrap(news.value("posts").asList?.first?.fields?["key"])
        setHidden([ClientSampleChannels.diary.id])
        try run.settle("hidden") { news.value("posts").asList?.isEmpty == true }
        _ = news.emitted?("newsOpen", [key])
        run.draw(3)
        XCTAssertNil(run.app.screens["history"])
        setHidden([])
        try run.settle("restored") { news.value("posts").asList?.first?.fields?["key"] == key }
    }

    func testSwitchingAccountsDropsThePreviousFeedAndItsPostTargets() throws {
        let run = try SampleApp(self)
        try run.tap("addAccount")
        try run.settle("new account") { run.shows("news-open") && run.app.screens["chats"] != nil }
        try run.tap("news-open")
        let news = try XCTUnwrap(run.app.screens["news"])
        try run.settle("posts") { news.value("posts").asList?.isEmpty == false }
        let post = try XCTUnwrap(news.value("posts").asList?.first?.fields?["key"])
        run.app.session.switchToAccount(run.account.id)
        try run.settle("chats") { run.shows("news-open") && run.shows("chats") }
        XCTAssertNil(run.app.screens["news"])
        XCTAssertEqual(news.emitted?("newsOpen", [post]), false)
        try run.tap("news-open")
        try run.settle("new feed") { run.app.screens["news"]?.value("posts").asList?.isEmpty == false }
        XCTAssertFalse(run.app.screens["news"] === news)
    }

    func testOpeningAPostDoesNotPickAForwardingDestination() throws {
        let run = try SampleApp(self, opensSettings: false)
        let window = try XCTUnwrap(run.app.window)
        try run.settle("chats") { run.shows("news-open") && run.app.screens["chats"] != nil }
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
        try run.tap("news-open")
        let news = try XCTUnwrap(run.app.screens["news"])
        try run.settle("posts") { news.value("posts").asList?.isEmpty == false }
        let key = try XCTUnwrap(news.value("posts").asList?.first?.fields?["key"]?.asString)
        try run.tap("news_post_block_\(key)")
        try run.settle("channel") { window.value("chat").fields?["title"]?.asString == "Cloud Diary" }
        XCTAssertEqual(window.value("forwarding"), preview)
        XCTAssertEqual(window.value("quote"), .null)
        try closeWithEscape(run)
        XCTAssertEqual(window.value("forwarding"), preview)
        XCTAssertTrue(chats.send("open", [row]))
        try run.settle("destination") { window.value("forwarding") == "" && window.value("quote").fields?["forward"] == true }
    }

    func testNewsAccessibilityNamesSelectionAndPress() throws {
        let run = try SampleApp(self, opensSettings: false)
        try run.settle("sidebar") { run.shows("news-open") }
        let window = try XCTUnwrap(run.app.window)
        let tab = try XCTUnwrap(window.accessNodes().first { $0.element.style.id == "news-open" })
        XCTAssertEqual(tab.label, run.app.strings.localized("News.Controller.News"))
        XCTAssertTrue(tab.allowed.contains(.press))
        window.perform(tab, .press, value: .nan, text: "")
        func firstPost(in screen: Screen) -> Access.Node? {
            screen.accessNodes().first { $0.label == "Cloud Diary" && $0.value == "Mostly stratus today" }
        }
        try run.settle("post") { firstPost(in: window) != nil }
        XCTAssertTrue(run.shows("news-close"))
        let news = try XCTUnwrap(run.app.screens["news"])
        let tabs = news.accessNodes().filter { $0.role == .radioButton }
        XCTAssertEqual(tabs.map(\.label), ["News.Controller.ForYou", "News.Controller.Added"].map { run.app.strings.localized($0) })
        XCTAssertEqual(tabs.compactMap(\.on), [true, false])
        let added = try XCTUnwrap(tabs.last)
        news.perform(added, .press, value: .nan, text: "")
        try run.settle("selected tab") {
            !news.value("loading").isTruthy && firstPost(in: news) != nil && news.accessNodes().filter { $0.role == .radioButton }.compactMap(\.on) == [false, true]
        }
        let post = try XCTUnwrap(firstPost(in: window))
        let owner = try XCTUnwrap(post.screen)
        XCTAssertTrue(owner === news)
        XCTAssertEqual(post.role, .button)
        XCTAssertTrue(post.allowed.contains(.press))
        owner.perform(post, .press, value: .nan, text: "")
        try run.settle("channel") { window.value("chat").fields?["title"]?.asString == "Cloud Diary" }
    }

    func testSampleTabsRefreshOpenAndReturnToNews() throws {
        let run = try SampleApp(self, opensSettings: false)
        XCTAssertNil(run.app.screens["news"])
        try run.tap("news-open")
        let news = try XCTUnwrap(run.app.screens["news"])
        func posts() -> [Value] { news.value("posts").asList ?? [] }
        try run.settle("recommended posts") { !posts().isEmpty && !news.value("loading").isTruthy }
        XCTAssertEqual(news.value("tab").asString, "forYou")
        XCTAssertTrue(posts().allSatisfy { $0.fields?["name"]?.asString == "Cloud Diary" })
        XCTAssertEqual(posts().first?.fields?["preview"]?.asString, "Mostly stratus today")
        try run.tap("news-tab-added")
        try run.settle("added posts") { news.value("tab").asString == "added" && !posts().isEmpty }
        let firstKey = try XCTUnwrap(posts().first?.fields?["key"]?.asString)
        let handle = news.emitted
        var opened: [String] = []
        news.emitted = { name, args in
            if name == "newsOpen", let target = args.first?.asString { opened.append(target) }
            return handle?(name, args) ?? false
        }
        news.show(["posts": []])
        try run.tap("news-refresh")
        try run.settle("refreshed posts") { posts().first?.fields?["key"]?.asString == firstKey && !news.value("loading").isTruthy }
        try run.tap("news_post_block_\(firstKey)")
        try run.settle("channel") { run.app.window?.value("chat").fields?["title"]?.asString == "Cloud Diary" }
        XCTAssertEqual(opened, [firstKey])
        let second = try XCTUnwrap(posts().dropFirst().first?.fields?["key"]?.asString)
        try run.tap("news_post_block_\(second)", button: 1)
        try run.pick(run.app.strings.localized("News.PostRowItem.ShowInChat"))
        try run.settle("another post") { opened == [firstKey, second] }
        try run.tap("news-close")
        XCTAssertNil(run.app.screens["news"])
        XCTAssertEqual(news.emitted?("newsOpen", [.string(firstKey)]), false)
        try run.tap("news-open")
        try run.settle("return to Added") { run.app.screens["news"]?.value("tab").asString == "added" }
        try run.tap("news-tab-forYou")
        try run.settle("back to For You") { news.value("tab").asString == "forYou" && !posts().isEmpty }
        try closeWithEscape(run)
    }

    private func closeWithEscape(_ run: SampleApp) throws {
        let previous = Desktop.screen
        Desktop.screen = run.app.window
        defer { Desktop.screen = previous }
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: "escape"))), 0)
        try run.settle("back to chats") { run.shows("news-open") && run.app.screens["news"] == nil }
    }
}

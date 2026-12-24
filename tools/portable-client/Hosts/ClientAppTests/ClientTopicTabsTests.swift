@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientTopicTabsTests: XCTestCase {
    private let tabbed = ClientSample.tabbed.id, merged = ClientSample.merged.id

    private func opened(_ forum: TelegramChannel, isUsed: Bool = true) throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false, presence: ClientPresence(isUsed: isUsed))
        try sample.tap(PeerAndThreadId(peerId: forum.id, threadId: nil).row)
        try sample.settle("the whole chat") { sample.history?.place == PeerAndThreadId(peerId: forum.id, threadId: nil) && sample.history?.isLoading == false && (sample.history?.count ?? 0) > 5 }
        return sample
    }

    private func separators(_ sample: SampleApp) -> [String] {
        (sample.history?.rows ?? []).filter { $0.data.fields?["kind"] == "topic" }.compactMap { $0.data.fields?["label"]?.asString }
    }

    private func panel(_ sample: SampleApp) -> [String: Value]? { sample.app.screens["topics"]?.value("panel").fields }

    private func wait(_ sample: SampleApp, _ topic: Int64?) throws {
        try sample.settle("topic \(topic ?? 0)") { sample.history?.place.threadId == topic && sample.history?.isLoading == false && (sample.history?.count ?? 0) > 0 }
    }

    func testAForumShowsItsTopicsTheWayItAsksTo() {
        func group(_ flags: TelegramChannelFlags) -> TelegramChannel { ClientSample.channel(1, "A", .group(TelegramChannelGroupInfo(flags: [])), flags: flags) }
        let asMessages = CachedChannelData().withUpdatedViewForumAsMessages(.known(true))
        XCTAssertEqual(ClientTopics.view(group([]), asMessages), .none)
        XCTAssertEqual(ClientTopics.view(group(.isForum), nil), .list)
        XCTAssertEqual(ClientTopics.view(group(.isForum), asMessages), .chat)
        XCTAssertEqual(ClientTopics.view(group([.isForum, .displayForumAsTabs]), asMessages), .tabs)
        XCTAssertEqual(ClientTopics.view(ClientSample.accounts[0].peer, nil), .none)
    }

    func testTabsFollowTheForum() throws {
        let sample = try opened(ClientSample.tabbed, isUsed: false)
        try sample.settle("tabs") { sample.shows("mf.5") }
        let items = panel(sample)?["items"]?.asList?.compactMap(\.fields) ?? []
        XCTAssertEqual(items.count, ClientSample.tabbedTopics.count)
        XCTAssertEqual(items.first?["id"], .int(Int(ClientSample.pinnedTopic)))
        XCTAssertEqual(items.filter { $0["pinnedIndex"]?.asInt != nil }.count, 1)
        XCTAssertEqual(items.first { $0["title"] == "Typefaces" }?["unreadCount"], 2)
        XCTAssertEqual(items.first { $0["title"] == "Photo walks" }?["muted"], true)
        XCTAssertNil(panel(sample)?["selectedId"]?.asInt)

        let index = try XCTUnwrap(items.firstIndex { $0["title"] == "Typefaces" }) + 1
        try sample.tap("mf.\(index)")
        try wait(sample, 3)
        XCTAssertEqual(panel(sample)?["selectedId"], 3)
        XCTAssertEqual(sample.app.window?.value("chat").fields?["forum"], "")
        XCTAssertEqual(sample.selected, PeerAndThreadId(peerId: tabbed, threadId: nil).row)
        XCTAssertFalse(separators(sample).contains("Typefaces"))
        sample.type("Try the italics")
        try sample.settle("the draft") { sample.app.window?.value("draft") == "Try the italics" }

        try sample.tap("mf.0")
        try wait(sample, nil)
        XCTAssertNil(panel(sample)?["selectedId"]?.asInt)
        try sample.settle("an empty composer") { sample.app.window?.value("draft") == "" }
        try sample.tap("mf.\(index)")
        try sample.settle("the kept draft") { sample.app.window?.value("draft") == "Try the italics" }
    }

    func testTabsLeaveWithTheirForum() throws {
        let sample = try opened(ClientSample.tabbed)
        try sample.settle("tabs") { sample.shows("mf.1") }
        try sample.tap(PeerAndThreadId(peerId: merged, threadId: nil).row)
        try sample.settle("the other forum") { sample.history?.peerId == merged }
        XCTAssertNil(sample.app.screens["topics"])
        XCTAssertEqual(sample.app.window?.value("topics"), false)
    }

    func testTheSwitchShowsTheTopicsInPlaceOfTheChats() throws {
        let sample = try opened(ClientSample.tabbed)
        try sample.tap("toggle")
        try sample.settle("the list of topics") { sample.place == ClientSample.tabbed.title && sample.rows.count == ClientSample.tabbedTopics.count }
        try sample.tap(PeerAndThreadId(peerId: tabbed, threadId: 2).row)
        try wait(sample, 2)
        XCTAssertEqual(panel(sample)?["selectedId"], 2)
        try sample.tap("toggle")
        try sample.settle("the chats") { sample.place.isEmpty && sample.chats.contains(tabbed) }
    }

    func testMessagesOfDifferentTopicsAreSeparated() throws {
        for forum in [ClientSample.tabbed, ClientSample.merged] {
            let sample = try opened(forum), history = try XCTUnwrap(sample.history)
            let names = separators(sample), titles = Set((forum.id == tabbed ? ClientSample.tabbedTopics : ClientSample.mergedTopics).map(\.title))
            XCTAssertGreaterThan(names.count, 2)
            XCTAssertTrue(titles.isSuperset(of: names))
            XCTAssertFalse(zip(names, names.dropFirst()).contains { $0 == $1 })
            let keys = history.rows.map(\.key)
            XCTAssertEqual(Dictionary(grouping: keys) { $0 }.filter { $1.count > 1 }.map(\.key), [])
        }
    }

    func testASeparatorOpensItsTopicAndTheChatComesBack() throws {
        let sample = try opened(ClientSample.merged)
        XCTAssertNil(sample.app.screens["topics"])
        let row = try XCTUnwrap(sample.history?.rows.last { $0.data.fields?["label"] == "Watering" })
        _ = sample.history?.screen.emitted?("drawnTopic", [.int(row.key)])
        try wait(sample, 3)
        XCTAssertTrue(separators(sample).isEmpty)
        try sample.tap("chat-topics")
        try wait(sample, nil)
        XCTAssertTrue(sample.place.isEmpty)
    }

    func testAReplyGoesToTheTopicOfTheMessage() throws {
        let sample = try opened(ClientSample.tabbed), history = try XCTUnwrap(sample.history)
        let target = try XCTUnwrap(history.entries.last { $0.message.threadId == 2 }?.message.id)
        history.send("It suits the paper", reply: target)
        history.send("See you all there", reply: nil)
        func topic(_ text: String) -> Int64? { history.entries.first { $0.message.text == text }?.message.threadId }
        try sample.settle("both messages") { topic("It suits the paper") != nil && topic("See you all there") != nil }
        XCTAssertEqual(topic("It suits the paper"), 2)
        XCTAssertEqual(topic("See you all there"), 1)
    }

    func testPinnedTabsKeepTheirNewOrder() throws {
        let sample = try opened(ClientSample.tabbed), peers = TelegramEngine(account: sample.account).peers
        try sample.settle("tabs") { sample.shows("mf.5") }
        let _ = peers.setForumChannelPinnedTopics(id: tabbed, threadIds: [5, 2]).start()
        try sample.settle("the new order") { (panel(sample)?["items"]?.asList ?? []).prefix(2).map { $0.fields?["id"] } == [5, 2] }
    }

    func testADeletedTopicDoesNotInterruptNews() throws {
        let sample = try opened(ClientSample.tabbed)
        try sample.settle("tabs") { sample.shows("mf.1") }
        try sample.tap("mf.1")
        try wait(sample, ClientSample.pinnedTopic)
        try sample.tap("tabs.item.news")
        try sample.settle("reader") { sample.shows("readerTabs") }
        let reader = try XCTUnwrap(sample.app.screens["news"])
        let _ = sample.account.postbox.transaction { [tabbed] in $0.setMessageHistoryThreadInfo(peerId: tabbed, threadId: ClientSample.pinnedTopic, info: nil) }.start()
        try wait(sample, nil)
        XCTAssertTrue(sample.app.screens["news"] === reader)
        XCTAssertTrue(sample.shows("readerTabs"))
        try sample.tap("tabs.item.chats")
        try sample.settle("all topics") { sample.shows("mf.1") }
        XCTAssertEqual(sample.history?.place, PeerAndThreadId(peerId: tabbed, threadId: nil))
    }

    func testADeletedTopicReturnsToAllMessages() throws {
        let sample = try opened(ClientSample.tabbed)
        try sample.settle("tabs") { sample.shows("mf.1") }
        try sample.tap("mf.1")
        try wait(sample, ClientSample.pinnedTopic)
        let _ = sample.account.postbox.transaction { [tabbed] in $0.setMessageHistoryThreadInfo(peerId: tabbed, threadId: ClientSample.pinnedTopic, info: nil) }.start()
        try wait(sample, nil)
        XCTAssertNotNil(sample.app.screens["topics"])
    }
}

@testable import ClientApp
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientNewestTests: XCTestCase {
    private static let button = "newest"

    private func open(_ sample: SampleApp, id: Int64 = 42, messages: Int = 400, unread: Int = 0, hole: ClosedRange<Int32>? = nil) throws -> (list: Element, peerId: PeerId) {
        let peer = ClientSample.user(id, "Robin Fisher").peer
        XCTAssertNotNil(first(sample.account.postbox.transaction { transaction -> Void in
            transaction.updatePeersInternal([peer]) { $1 }
            let stored = (1 ... messages).filter { hole?.contains(Int32($0)) != true }.map { index in
                StoreMessage(id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: Int32(index)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_700_000_000 + Int32(index),
                             flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peer.id, text: "Note \(index)", attributes: [], media: [])
            }
            ClientSample.keep(stored, in: peer.id, last: Int32(messages), unread: Int32(unread), transaction)
            if let hole { transaction.addHole(peerId: peer.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: hole) }
        }))
        if sample.shows("settings-close") { try sample.tap("settings-close") }
        let old = sample.app.screens["history"]
        try XCTUnwrap(sample.app.screens["chats"]).send("open", [.string("chat-\(peer.id.toInt64())")])
        try sample.settle("history") { sample.app.screens["history"] !== old && (sample.app.screens["history"]?.scroller?.maxScrollOffset ?? 0) > 0 }
        sample.draw(5)
        return (try XCTUnwrap(sample.app.screens["history"]?.scroller), peer.id)
    }

    private func distance(_ list: Element) -> CGFloat { list.maxScrollOffset - list.scrollOffset.y }

    private func unread(_ sample: SampleApp, _ peerId: PeerId) -> Int {
        first(sample.account.postbox.transaction { Int($0.getCombinedPeerReadState(peerId)?.count ?? 0) }) ?? -1
    }

    private func isLoaded(_ sample: SampleApp, _ peerId: PeerId, last id: Int32) throws -> Bool {
        let place = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id)
        let key = try XCTUnwrap(first(sample.account.postbox.transaction { $0.getMessage(place).map { Int($0.stableId) } }) ?? nil)
        return sample.app.screens["history"]?.value("rows").asList?.last?.fields?["k"]?.asInt == key
    }

    func testButtonShowsOnlyAwayFromTheEnd() throws {
        let sample = try SampleApp(self), (list, _) = try open(sample)
        XCTAssertEqual(distance(list), 0, accuracy: 0.5)
        XCTAssertFalse(sample.shows(Self.button))
        try sample.scroll("history", by: 60)
        sample.draw(5)
        XCTAssertEqual(distance(list), 60, accuracy: 0.5)
        XCTAssertFalse(sample.shows(Self.button))
        try sample.scroll("history", by: 40)
        try sample.settle("button") { sample.shows(Self.button) }
        XCTAssertEqual(sample.texts(Self.button), [])
        try sample.scroll("history", by: -200)
        try sample.settle("no button at the end") { !sample.shows(Self.button) }
    }

    func testAChatOpensAtItsEndWithoutASlide() throws {
        let sample = try SampleApp(self), chats = try XCTUnwrap(sample.app.screens["chats"])
        chats.send("open", [.string("chat-\(PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7)).toInt64())")])
        let history = try XCTUnwrap(sample.app.screens["history"])
        XCTAssertEqual(history.structuralAnimation, 0)
        try sample.settle("history") { (history.scroller?.maxScrollOffset ?? 0) > 0 }
        sample.draw(1)
        XCTAssertGreaterThan(history.structuralAnimation, 0)
    }

    func testButtonAsksForItsOwnFrame() throws {
        let sample = try SampleApp(self)
        _ = try open(sample)
        let window = try XCTUnwrap(sample.app.window), size = window.size
        window.scroll(CGPoint(x: size.width - 100, y: size.height / 2), dx: 0, dy: 500, precise: true)
        window.frame(size, scale: 1, time: 100)
        window.frame(size, scale: 1, time: 101)
        XCTAssertTrue(sample.shows(Self.button))
    }

    func testArrowIsCenteredInTheCornerOfTheHistory() throws {
        let sample = try SampleApp(self)
        _ = try open(sample)
        try sample.scroll("history", by: 500)
        try sample.settle("button") { sample.shows(Self.button) }
        sample.draw(5)
        let history = try XCTUnwrap(sample.area("history")), target = try XCTUnwrap(sample.area(Self.button)), arrow = try XCTUnwrap(sample.area("icon.chatNavigation.scroller"))
        XCTAssertEqual(target, CGRect(x: history.maxX - 64, y: history.maxY - 64, width: 64, height: 64))
        XCTAssertEqual(arrow.midX, target.midX, accuracy: 0.5)
        XCTAssertEqual(arrow.midY, target.midY, accuracy: 0.5)
    }

    func testClickReturnsToTheEndAndKeepsTheMessageFieldFocused() throws {
        let sample = try SampleApp(self), (list, _) = try open(sample)
        sample.type("half")
        (0 ..< 2).forEach { _ in sample.press("left") }
        try sample.scroll("history", by: 500)
        try sample.tap(Self.button)
        try sample.settle("the end") { distance(list) < 0.5 && !sample.shows(Self.button) }
        XCTAssertEqual(sample.app.window?.editing, true)
        sample.type("-")
        XCTAssertEqual(sample.app.window?.value("draft").asString, "ha-lf")
    }

    func testClickLoadsTheNewestMessagesWhenTheyAreNotLoaded() throws {
        let sample = try SampleApp(self), (list, peerId) = try open(sample)
        for _ in 0 ..< 60 where try isLoaded(sample, peerId, last: 400) {
            try sample.scroll("history", by: 3_000)
            sample.draw(3)
        }
        XCTAssertFalse(try isLoaded(sample, peerId, last: 400))
        try sample.tap(Self.button)
        try sample.settle("the end") { distance(list) < 0.5 && !sample.shows(Self.button) }
        sample.draw(10)
        XCTAssertTrue(try isLoaded(sample, peerId, last: 400))
        XCTAssertEqual(distance(list), 0, accuracy: 0.5)
    }

    func testClickWinsOverThePageRequestedInTheSameFrame() throws {
        let sample = try SampleApp(self), (list, peerId) = try open(sample, messages: 800, unread: 700)
        try sample.settle("button") { sample.shows(Self.button) }
        let window = try XCTUnwrap(sample.app.window), size = window.size
        window.scroll(CGPoint(x: size.width - 100, y: size.height / 2), dx: 0, dy: 300 - distance(list), precise: true)
        window.frame(size, scale: 1, time: 100)
        XCTAssertEqual(sample.app.screens["history"].map { _ in window.emitted?("newest", []) }, true)
        try sample.settle("the end") { distance(list) < 0.5 && !sample.shows(Self.button) }
        XCTAssertTrue(try isLoaded(sample, peerId, last: 800))
    }

    func testClickPassesAHoleThatIsStillLoading() throws {
        let sample = try SampleApp(self), (list, peerId) = try open(sample, unread: 380, hole: 150 ... 250)
        try sample.settle("button") { sample.shows(Self.button) }
        for _ in 0 ..< 10 {
            try sample.scroll("history", by: -distance(list))
            sample.draw(3)
        }
        XCTAssertEqual(distance(list), 0, accuracy: 0.5)
        XCTAssertTrue(sample.shows(Self.button))
        XCTAssertFalse(try isLoaded(sample, peerId, last: 400))
        try sample.tap(Self.button)
        try sample.settle("the end") { distance(list) < 0.5 && !sample.shows(Self.button) }
        XCTAssertTrue(try isLoaded(sample, peerId, last: 400))
    }

    func testButtonStaysAtTheEndOfAPageWithNewerMessagesBehindIt() throws {
        let sample = try SampleApp(self), (list, peerId) = try open(sample, messages: 800, unread: 700)
        try sample.settle("button") { sample.shows(Self.button) }
        try sample.scroll("history", by: -distance(list))
        XCTAssertFalse(try isLoaded(sample, peerId, last: 800))
        for _ in 0 ..< 5 {
            XCTAssertNotEqual(sample.app.window?.value("newest"), .null)
            sample.draw(1)
        }
    }

    func testButtonLeavesWhenTheHistoryIsCleared() throws {
        let sample = try SampleApp(self), (_, peerId) = try open(sample)
        try sample.scroll("history", by: 500)
        try sample.settle("button") { sample.shows(Self.button) }
        XCTAssertNotNil(first(sample.account.postbox.transaction { transaction -> Void in
            transaction.clearHistory(peerId, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .all, forEachMedia: nil)
        }))
        try sample.settle("no button in an empty chat") { !sample.shows(Self.button) }
    }

    func testButtonCountsUnreadMessages() throws {
        let sample = try SampleApp(self), (list, peerId) = try open(sample, unread: 150)
        try sample.settle("count") { sample.texts(Self.button) == [String(unread(sample, peerId))] }
        let before = unread(sample, peerId)
        XCTAssertGreaterThan(before, 0)
        XCTAssertLessThan(before, 150)
        try sample.scroll("history", by: -400)
        try sample.settle("smaller count") {
            let left = unread(sample, peerId)
            return left < before && sample.texts(Self.button) == [String(left)]
        }
        try sample.tap(Self.button)
        try sample.settle("everything read") { distance(list) < 0.5 && unread(sample, peerId) == 0 && !sample.shows(Self.button) }
    }

    func testButtonCountsTheUnreadMessagesOfItsTopicOnly() throws {
        let sample = try SampleApp(self, opensSettings: false), place = PeerAndThreadId(peerId: ClientSample.forum.id, threadId: 90)
        XCTAssertNotNil(first(sample.account.postbox.transaction { transaction -> Void in
            let author = ClientSample.people[0].peer.id
            _ = transaction.addMessages((Int32(1000) ..< 1200).map { id in
                StoreMessage(id: MessageId(peerId: place.peerId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: place.threadId, timestamp: 1_700_000_000 + id,
                             flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: author, text: "Note \(id)", attributes: [], media: [])
            }, location: .UpperHistoryBlock)
            transaction.closeHistoryRange(peerId: place.peerId, threadId: 90, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1)
            let data = MessageHistoryThreadData(creationDate: 1_700_000_000, isOwnedByMe: false, author: author, info: EngineMessageHistoryThread.Info(title: "Notes", icon: nil, iconColor: 0), incomingUnreadCount: 100, isMarkedUnread: false,
                                                maxIncomingReadId: 1099, maxKnownMessageId: 1199, maxOutgoingReadId: 1199, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
            guard let entry = CodableEntry(data) else { return XCTFail("no topic") }
            transaction.setMessageHistoryThreadInfo(peerId: place.peerId, threadId: 90, info: StoredMessageHistoryThreadInfo(data: entry, summary: StoredMessageHistoryThreadInfo.Summary(totalUnreadCount: 100, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 1199)))
        }))
        func left() -> Int {
            Int((first(sample.account.postbox.transaction { $0.getMessageHistoryThreadInfo(peerId: place.peerId, threadId: 90)?.data.get(MessageHistoryThreadData.self) }) ?? nil)?.incomingUnreadCount ?? -1)
        }
        try sample.settle("chats") { !sample.chats.isEmpty }
        sample.app.main?.open(place)
        try sample.settle("topic") { sample.history?.place == place && sample.history?.isLoading == false && sample.shows(Self.button) }
        try sample.settle("count of the topic") { left() > 0 && sample.texts(Self.button) == [String(left())] }
        XCTAssertNotEqual(left(), unread(sample, place.peerId))
        try sample.tap(Self.button)
        try sample.settle("everything read") { left() == 0 && !sample.shows(Self.button) }
    }

    func testButtonLeavesWithItsChat() throws {
        let sample = try SampleApp(self)
        _ = try open(sample)
        try sample.scroll("history", by: 500)
        try sample.settle("button") { sample.shows(Self.button) }
        let (list, _) = try open(sample, id: 43)
        XCTAssertEqual(distance(list), 0, accuracy: 0.5)
        try sample.settle("no button in the other chat") { !sample.shows(Self.button) }
    }

    func testButtonNamesItselfAndItsCount() throws {
        let sample = try SampleApp(self), (_, peerId) = try open(sample, unread: 150)
        try sample.settle("count") { sample.texts(Self.button) == [String(unread(sample, peerId))] }
        let style = try XCTUnwrap(sample.element(Self.button)?.style)
        XCTAssertEqual(style.accessibilityLabel, sample.app.strings.localized("VoiceOver.Common.ScrollToBottom"))
        XCTAssertEqual(style.accessibilityRole, "button")
        XCTAssertEqual(style.accessibilityValue.asString, sample.app.strings.formatted("VoiceOver.Chat.UnreadMessages", [.int(unread(sample, peerId))]))
    }
}

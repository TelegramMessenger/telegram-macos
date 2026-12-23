@testable import ClientApp
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientSearchFeedTests: XCTestCase {
    private final class Request {
        let query: ClientSearchQuery
        let shown: Int?
        let reply = ValuePipe<ClientSearchPage>()
        var isCancelled = false

        init(_ query: ClientSearchQuery, _ shown: Int?) { (self.query, self.shown) = (query, shown) }
    }

    private let chat = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7))
    private let mira = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))
    private var requests: [Request] = []
    private var changes = 0

    private func feed() -> ClientSearchFeed {
        let feed = ClientSearchFeed { [unowned self] query, cursor in
            var shown: Int?
            if case let .sample(count)? = cursor { shown = count }
            let request = Request(query, shown)
            self.requests.append(request)
            return Signal { subscriber in
                let replies = request.reply.signal().start(next: { subscriber.putNext($0) })
                return ActionDisposable {
                    request.isCancelled = true
                    replies.dispose()
                }
            }
        }
        feed.changed = { [unowned self] in self.changes += 1 }
        return feed
    }

    private func query(_ tab: ClientSearchTab, text: String = "") -> ClientSearchQuery {
        var query = ClientSearchQuery()
        (query.tab, query.text) = (tab, text)
        return query
    }

    private func page(_ ids: ClosedRange<Int32>, next: Int? = nil, author: Peer? = nil) -> ClientSearchPage {
        ClientSearchPage(messages: ids.map { id in
            Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: id, flags: [], tags: [],
                    globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: "", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                    associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }, next: next.map { .sample($0) })
    }

    private func ids(_ feed: ClientSearchFeed) -> [Int32] { feed.messages.map(\.id.id) }

    private func settle(_ seconds: Double = 0.5) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    func testChangingTheTabCancelsTheSearchAndDropsItsReply() {
        let feed = feed()
        feed.search(query(.photos), typed: false)
        feed.search(query(.files), typed: false)
        XCTAssertTrue(requests[0].isCancelled)
        requests[0].reply.putNext(page(1 ... 3))
        settle(0.05)
        XCTAssertEqual(ids(feed), [])
        XCTAssertTrue(feed.isSearching)
        XCTAssertEqual(changes, 0)
        requests[1].reply.putNext(page(8 ... 9))
        settle(0.05)
        XCTAssertEqual(ids(feed), [8, 9])
        XCTAssertFalse(feed.isSearching)
        XCTAssertFalse(requests[1].isCancelled)
        XCTAssertEqual(requests.map(\.query.tab), [.photos, .files])
    }

    func testAReplyQueuedBeforeTheChangeIsDropped() {
        let feed = feed(), sent = DispatchSemaphore(value: 0)
        feed.search(query(.photos), typed: false)
        DispatchQueue.global().async { [requests] in
            requests[0].reply.putNext(self.page(1 ... 3))
            sent.signal()
        }
        sent.wait()
        feed.search(query(.links), typed: false)
        settle(0.05)
        XCTAssertEqual(ids(feed), [])
        XCTAssertEqual(changes, 0)
    }

    func testPagesFollowEachOtherAndStopAtTheEnd() {
        let feed = feed()
        feed.search(query(.links), typed: false)
        feed.more()
        XCTAssertEqual(requests.count, 1)
        requests[0].reply.putNext(page(1 ... 2, next: 2))
        settle(0.05)
        feed.more()
        feed.more()
        XCTAssertEqual(requests.map(\.shown), [nil, 2])
        requests[1].reply.putNext(page(1 ... 4))
        settle(0.05)
        XCTAssertEqual(ids(feed), [1, 2, 3, 4])
        feed.more()
        XCTAssertEqual(requests.count, 2)
    }

    func testAPageThatAddsNothingEndsPaging() {
        let feed = feed()
        feed.search(query(.links), typed: false)
        requests[0].reply.putNext(page(1 ... 2, next: 2))
        settle(0.05)
        feed.more()
        requests[1].reply.putNext(page(1 ... 2, next: 2))
        settle(0.05)
        feed.more()
        XCTAssertEqual(requests.count, 2)
    }

    func testAFilterStartsPagingOverAndDropsTheOldPage() {
        let feed = feed()
        feed.search(query(.links), typed: false)
        requests[0].reply.putNext(page(1 ... 2, next: 2))
        settle(0.05)
        feed.more()
        var filtered = query(.links)
        filtered.dates = ClientSearchDates(day: Date())
        feed.search(filtered, typed: false)
        XCTAssertTrue(requests[1].isCancelled)
        XCTAssertEqual(ids(feed), [])
        requests[1].reply.putNext(page(1 ... 4))
        settle(0.05)
        XCTAssertEqual(ids(feed), [])
        XCTAssertNil(requests[2].shown)
        XCTAssertEqual(requests[2].query.location, filtered.location)
        feed.search(query(.links), typed: false)
        XCTAssertNil(requests[3].shown)
        XCTAssertEqual(requests[3].query.location, query(.links).location)
    }

    func testTypingWaitsAndKeepsRowsUntilTheAnswer() {
        let feed = feed()
        feed.search(query(.chats, text: "n"), typed: true)
        settle()
        requests[0].reply.putNext(page(1 ... 2))
        settle()
        XCTAssertEqual(ids(feed), [1, 2])
        feed.search(query(.chats, text: "nothing"), typed: true)
        XCTAssertEqual(ids(feed), [1, 2])
        XCTAssertTrue(feed.isSearching)
        settle()
        feed.search(query(.chats, text: "nothing at all"), typed: true)
        requests[1].reply.putNext(page(1 ... 1))
        settle()
        XCTAssertEqual(ids(feed), [1, 2])
        requests[2].reply.putNext(ClientSearchPage(messages: []))
        settle()
        XCTAssertEqual(ids(feed), [])
        XCTAssertFalse(feed.isSearching)
    }

    func testStoppingForgetsEverything() {
        let feed = feed()
        feed.search(query(.music), typed: false)
        requests[0].reply.putNext(page(1 ... 2, next: 2))
        settle(0.05)
        feed.stop()
        XCTAssertEqual(ids(feed), [])
        feed.more()
        XCTAssertEqual(requests.count, 1)
        XCTAssertFalse(feed.isSearching)
    }

    func testOnlyTheChosenSenderIsShown() {
        let feed = feed(), author = TelegramUser(id: mira, accessHash: nil, firstName: "Mira", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
                                                 nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        var limited = ClientSearchQuery()
        limited.limit(to: mira, sender: mira)
        feed.search(limited, typed: false)
        requests[0].reply.putNext(ClientSearchPage(messages: page(1 ... 2, author: author).messages + page(3 ... 5).messages))
        settle(0.05)
        XCTAssertEqual(ids(feed), [1, 2])
    }
}

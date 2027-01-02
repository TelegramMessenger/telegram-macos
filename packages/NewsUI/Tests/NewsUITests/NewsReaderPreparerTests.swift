import ChatModeTypes
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import UITestSupport
import XCTest
import NewsRules
@testable import NewsUI

final class NewsReaderPreparerTests: XCTestCase {
    private final class FixedRow: NewsRow {
        let fixedHeight: CGFloat

        init(_ size: CGSize, stableId: AnyHashable, height: CGFloat) {
            self.fixedHeight = height
            super.init(size, stableId: stableId)
        }

        override var height: CGFloat {
            fixedHeight
        }
    }

    private var made: [AnyHashable] = []

    override func setUp() {
        super.setUp()
        TestTheme.once
        made = []
    }

    private static let channel = TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(7)), accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)

    private static func post(_ id: Int32, text: String? = nil, _ entities: [MessageTextEntity] = []) -> NewsPost {
        let peer = channel
        let messageId = EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id)
        let message = EngineMessage(stableId: UInt32(id), stableVersion: 0, id: messageId, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000 - id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: .channel(peer), text: text ?? "Post \(id)", attributes: entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)], media: [], peers: [:], associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        var post = NewsPost(identity: "post\(id)", position: EngineFeedPosition(date: 1_700_000_000 - id, peerId: peer.id, id: id), messageId: messageId, message: message, mediaMessage: nil, media: nil, peer: .channel(peer))
        post.displayMode = .expanded
        post.locksDisplayMode = true
        return post
    }

    private static func entries(_ count: Int) -> [NewsEntry] {
        (0 ..< count).map { NewsEntry(index: $0, content: .post(post: post(Int32($0 + 1)), isActive: false, hidesSeparator: false, feedback: nil)) }
    }

    private func preparer() -> NewsReaderPreparer {
        NewsReaderPreparer(generation: Atomic(value: 0), makeRow: { [weak self] entry, size in
            self?.made.append(entry.stableId)
            return FixedRow(size, stableId: entry.stableId, height: 100)
        })
    }

    private static let size = CGSize(width: 500, height: 0)

    func testACompactPostShowsADateInTheTimeOfTheReader() {
        let format = MessageTextEntityType.DateTimeFormat.full(timeFormat: .short, dateFormat: nil, dayOfWeek: false)
        let time = formatDateTimeEntity(format: format, date: 1_700_000_000)
        let entities: [MessageTextEntity] = [.init(range: 8 ..< 12, type: .FormattedDate(format: format, date: 1_700_000_000)), .init(range: 14 ..< 17, type: .Strikethrough)]
        let compact = newsPostText(Self.post(1, text: "Live at noon, Ada", entities))
        XCTAssertEqual(compact.text, "Live at \(time), Ada")
        XCTAssertEqual(compact.entities.last?.range, 10 + time.utf16.count ..< 13 + time.utf16.count)
    }

    func testASpoilerIsCutWithItsPost() {
        let compact = newsPostText(Self.post(1, text: String(repeating: "The word ", count: 200), [.init(range: 4 ..< 1800, type: .Spoiler)]))
        XCTAssertEqual(compact.entities, [.init(range: 4 ..< 1000, type: .Spoiler)])
        var found = Self.post(2, text: String(repeating: "word ", count: 6) + "\u{FF9E}" + String(repeating: "\u{301}", count: 1100) + " needle", [.init(range: 0 ..< 1100, type: .Spoiler)])
        found.searchQuery = "needle"
        XCTAssertEqual(newsPostText(found).entities, [])
    }

    func testAPostLeavesOutThePicturesThatTheChatCovers() throws {
        let peer = Self.channel
        let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [.init(dimensions: .init(width: 40, height: 40), resource: LocalFileMediaResource(fileId: 1), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let messages = [1, 2].map { (id: Int32) in
            EngineMessage(stableId: UInt32(id), stableVersion: 0, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: .channel(peer), text: "", attributes: [], media: [.image(photo)], peers: [:], associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        let entry = EngineFeedEntry(position: .init(date: 1_700_000_000, peerId: peer.id, id: 2), messageIds: messages.map(\.id), groupingKey: 5, recommendations: nil)
        func post(covered: Set<Int32>, channel: EnginePeer?) throws -> NewsPost {
            let resolved = NewsResolvedMessages(ids: entry.messageIds, messages: Dictionary(uniqueKeysWithValues: messages.map { ($0.id, $0) }), peers: [peer.id: channel]) { covered.contains($0.id.id) }
            XCTAssertTrue(resolved.peers.keys.contains(peer.id))
            return try XCTUnwrap(newsPosts([entry], resolved: resolved).first)
        }
        let posts = try [[], [1], [1, 2]].map { try post(covered: $0, channel: .channel(peer)) }
        XCTAssertEqual(try post(covered: [], channel: nil), posts[0])
        XCTAssertTrue(posts[0].albumMessages.elementsEqual(messages, by: ===))
        XCTAssertEqual(posts.map { $0.galleryItems.map(\.0.id.id) }, [[1, 2], [2], []])
        XCTAssertEqual(posts.map { $0.mediaMessage?.id.id }, [1, 2, nil])
        XCTAssertNotEqual(posts[0], posts[1])
    }

    func testPostEntryEqualityUsesContentButIgnoresIndex() {
        let post = Self.post(1)
        let entry = NewsEntry(index: 0, content: .post(post: post, isActive: false, hidesSeparator: false, feedback: nil))
        XCTAssertEqual(entry, NewsEntry(index: 4, content: .post(post: post, isActive: false, hidesSeparator: false, feedback: nil)))
        XCTAssertNotEqual(entry, NewsEntry(index: 0, content: .post(post: Self.post(2), isActive: false, hidesSeparator: false, feedback: nil)))
        XCTAssertNotEqual(entry, NewsEntry(index: 0, content: .post(post: post, isActive: true, hidesSeparator: false, feedback: nil)))
        XCTAssertNotEqual(entry, NewsEntry(index: 0, content: .post(post: post, isActive: false, hidesSeparator: true, feedback: nil)))
        XCTAssertNotEqual(entry, NewsEntry(index: 0, content: .post(post: post, isActive: false, hidesSeparator: false, feedback: NewsPostRowFeedback(swipes: false, fading: false, appearTime: nil))))
        let panel = NewsEntry(index: 0, content: .feedback(post: post, phase: .asking, fading: false, appearTime: nil))
        XCTAssertEqual(panel, NewsEntry(index: 4, content: .feedback(post: post, phase: .asking, fading: false, appearTime: nil)))
        XCTAssertNotEqual(panel, NewsEntry(index: 0, content: .feedback(post: post, phase: .asking, fading: true, appearTime: nil)))
        XCTAssertNotEqual(panel, NewsEntry(index: 0, content: .feedback(post: post, phase: .asking, fading: false, appearTime: 1)))
        XCTAssertNotEqual(panel, NewsEntry(index: 0, content: .feedback(post: post, phase: .done(.hideChannel), fading: false, appearTime: nil)))
        XCTAssertNotEqual(entry, panel)

        let category = EngineInterestCategory(id: 1, title: "News", emoji: nil, emojiFileId: nil)
        let interests = NewsEntry(index: 0, content: .interests(categories: [category], selected: [], touched: false))
        XCTAssertEqual(interests, NewsEntry(index: 4, content: .interests(categories: [category], selected: [], touched: false)))
        XCTAssertNotEqual(interests, NewsEntry(index: 0, content: .interests(categories: [], selected: [], touched: false)))
        XCTAssertNotEqual(interests, NewsEntry(index: 0, content: .interests(categories: [category], selected: [1], touched: false)))
        XCTAssertNotEqual(interests, NewsEntry(index: 0, content: .interests(categories: [category], selected: [], touched: true)))
    }

    func testTheFirstPassBuildsOnlyTheWindowAroundTheTopAndLeavesTheRestPending() throws {
        let preparer = preparer()
        let prepared = try XCTUnwrap(preparer.prepare(NewsReaderPreparerTests.entries(40), appearance: appAppearance, feed: 0, priority: NewsReaderPriority(), band: NewsReaderBand(), initialSize: NewsReaderPreparerTests.size))
        XCTAssertEqual(prepared.update.inserted.count, NewsReaderPreparer.firstWindow)
        XCTAssertEqual(prepared.pending, 40 - NewsReaderPreparer.firstWindow)
        XCTAssertEqual(made.count, NewsReaderPreparer.firstWindow)
        XCTAssertTrue(prepared.windowed)
    }

    func testLaterPassesInsertTheRestNearestTheAnchorFirstAsFullRows() throws {
        let preparer = preparer()
        let entries = NewsReaderPreparerTests.entries(40)
        _ = try XCTUnwrap(preparer.prepare(entries, appearance: appAppearance, feed: 0, priority: NewsReaderPriority(), band: NewsReaderBand(), initialSize: NewsReaderPreparerTests.size))
        made = []
        let prepared = try XCTUnwrap(preparer.prepare(entries, appearance: appAppearance, feed: 0, priority: NewsReaderPriority(), band: NewsReaderBand(), initialSize: NewsReaderPreparerTests.size))
        XCTAssertEqual(prepared.update.inserted.count, 40 - NewsReaderPreparer.firstWindow)
        XCTAssertTrue(prepared.update.inserted.allSatisfy { $0.1 is FixedRow && $0.1.height == 100 })
        XCTAssertTrue(prepared.update.updated.isEmpty)
        XCTAssertEqual(prepared.pending, 0)
        XCTAssertEqual(made.count, 40 - NewsReaderPreparer.firstWindow)
    }

    func testAnUnchangedPassReusesEveryRowAndChangesNothing() throws {
        let preparer = preparer()
        let entries = NewsReaderPreparerTests.entries(20)
        _ = try XCTUnwrap(preparer.prepare(entries, appearance: appAppearance, feed: 0, priority: NewsReaderPriority(), band: NewsReaderBand(), initialSize: NewsReaderPreparerTests.size))
        _ = try XCTUnwrap(preparer.prepare(entries, appearance: appAppearance, feed: 0, priority: NewsReaderPriority(), band: NewsReaderBand(), initialSize: NewsReaderPreparerTests.size))
        made = []
        let prepared = try XCTUnwrap(preparer.prepare(entries, appearance: appAppearance, feed: 0, priority: NewsReaderPriority(), band: NewsReaderBand(), initialSize: NewsReaderPreparerTests.size))
        XCTAssertTrue(prepared.update.inserted.isEmpty && prepared.update.updated.isEmpty && prepared.update.deleted.isEmpty)
        XCTAssertTrue(made.isEmpty)
    }

    func testShadowPreparationResumesAfterItsMinimumBudgetBatch() throws {
        let preparer = preparer()
        let band = NewsReaderBand(anchor: "post4", visible: [], screen: 800)
        _ = try XCTUnwrap(preparer.prepare(Self.entries(8), appearance: appAppearance, feed: 0, priority: NewsReaderPriority(), band: band, initialSize: Self.size))
        preparer.noteMerged(.expanded)
        let first = preparer.prepareOtherMode(band: band, budget: 0, initialSize: Self.size)
        XCTAssertEqual([first.measured, first.pending, first.rows], [4, 4, 4])
        let second = preparer.prepareOtherMode(band: band, budget: 0, initialSize: Self.size)
        XCTAssertEqual([second.measured, second.pending, second.rows], [4, 0, 8])
        let third = preparer.prepareOtherMode(band: band, budget: 0, initialSize: Self.size)
        XCTAssertEqual([third.measured, third.pending, third.rows], [0, 0, 8])
    }

    func testASupersededPassReturnsNothing() throws {
        let generation = Atomic<Int>(value: 0)
        let preparer = NewsReaderPreparer(generation: generation, makeRow: { entry, size in
            _ = generation.modify { $0 + 1 }
            return FixedRow(size, stableId: entry.stableId, height: 100)
        })
        XCTAssertNil(preparer.prepare(NewsReaderPreparerTests.entries(20), appearance: appAppearance, feed: 0, priority: NewsReaderPriority(), band: NewsReaderBand(), initialSize: NewsReaderPreparerTests.size))
    }

    func testSearchReusesRowsAcrossReordersAndResetsOnNewResults() throws {
        let results = ValuePromise<NewsSearchResults?>(nil, ignoreRepeated: true)
        let presentation = ValuePromise(NewsSearchPresentation(mode: .expanded), ignoreRepeated: true)
        let prepared = Atomic<[NewsPost]>(value: [])
        var latest: NewsSearchItems?
        var ready = expectation(description: "initial")
        let stream = newsSearchItems(results: results.get(), presentation: presentation.get(), initialSize: Atomic(value: Self.size)) { entry, size in
            guard case let .post(post, false, false, nil) = entry.content else {
                XCTFail("Expected an unselected search post")
                return NewsRow(size, stableId: entry.stableId)
            }
            _ = prepared.modify { $0 + [post] }
            return NewsRow(size, stableId: entry.stableId)
        }
        let subscription = stream.start(next: {
            latest = $0
            ready.fulfill()
        })
        defer { subscription.dispose() }
        wait(for: [ready], timeout: 5)
        XCTAssertEqual(latest?.items.count, 0)
        XCTAssertEqual(latest?.scrollsToTop, false)

        func receive(_ result: NewsSearchResults) throws -> NewsSearchItems {
            ready = expectation(description: result.query)
            results.set(result)
            wait(for: [ready], timeout: 5)
            return try XCTUnwrap(latest)
        }

        let first = Self.post(1)
        let second = Self.post(2)
        let found = try receive(.posts(query: "one", posts: [first, second]))
        XCTAssertTrue(found.scrollsToTop)
        let items = found.items
        let posts = prepared.with { $0 }
        XCTAssertEqual(posts.map(\.searchQuery), ["one", "one"])
        XCTAssertEqual(posts.map(\.surface), [.search, .search])
        XCTAssertEqual(posts.map(\.presentationScope), [2, 2])
        let reordered = try receive(.posts(query: "one", posts: [second, first]))
        XCTAssertFalse(reordered.scrollsToTop)
        XCTAssertTrue(reordered.items[0] === items[1] && reordered.items[1] === items[0])
        let refined = try receive(.posts(query: "one more", posts: [first]))
        XCTAssertFalse(refined.items[0] === items[0])
        XCTAssertEqual(prepared.with { $0.last?.searchQuery }, "one more")
        let failed = try receive(.failed(query: "two"))
        XCTAssertTrue(failed.items.isEmpty)
        XCTAssertFalse(failed.scrollsToTop)
        let new = try receive(.posts(query: "three", posts: [first]))
        XCTAssertTrue(new.scrollsToTop)
        XCTAssertFalse(new.items[0] === items[0])
        XCTAssertEqual(prepared.with { $0.last?.searchQuery }, "three")
    }
}

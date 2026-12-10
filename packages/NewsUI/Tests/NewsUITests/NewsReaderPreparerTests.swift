import AppKit
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import XCTest
@testable import NewsUI

final class NewsReaderPreparerTests: XCTestCase {
    private final class FixedRow: NewsRow {
        let fixedHeight: CGFloat

        init(_ size: NSSize, stableId: AnyHashable, height: CGFloat) {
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
        NewsTestTheme.install()
        made = []
    }

    private static let channel = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(7)), accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)

    private static func post(_ id: Int32) -> NewsPost {
        let peer = channel
        let messageId = MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id)
        let message = Message(stableId: UInt32(id), stableVersion: 0, id: messageId, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000 - id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: "Post \(id)", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        var post = NewsPost(identity: "post\(id)", position: EngineFeedPosition(date: 1_700_000_000 - id, peerId: peer.id, id: id), messageId: messageId, message: message, mediaMessage: nil, media: nil, peer: peer)
        post.displayMode = .expanded
        post.locksDisplayMode = true
        return post
    }

    private static func entries(_ count: Int) -> [NewsEntry] {
        (0 ..< count).map { .post(index: $0, post: post(Int32($0 + 1)), isActive: false, hidesSeparator: false, feedback: nil) }
    }

    private func preparer() -> NewsReaderPreparer {
        NewsReaderPreparer(generation: Atomic(value: 0), makeRow: { [weak self] entry, size in
            self?.made.append(entry.stableId)
            return FixedRow(size, stableId: entry.stableId, height: 100)
        })
    }

    private static let size = NSSize(width: 500, height: 0)

    func testTheFirstPassBuildsOnlyTheWindowAroundTheTopAndLeavesTheRestPending() throws {
        let preparer = preparer()
        let prepared = try XCTUnwrap(preparer.prepare(NewsReaderPreparerTests.entries(40), appearance: appAppearance, feed: 0, priority: NewsReaderPriority(), initialSize: NewsReaderPreparerTests.size))
        XCTAssertEqual(prepared.update.inserted.count, NewsReaderPreparer.firstWindow)
        XCTAssertEqual(prepared.pending, 40 - NewsReaderPreparer.firstWindow)
        XCTAssertEqual(made.count, NewsReaderPreparer.firstWindow)
        XCTAssertTrue(prepared.windowed)
    }

    func testLaterPassesInsertTheRestNearestTheAnchorFirstAsFullRows() throws {
        let preparer = preparer()
        let entries = NewsReaderPreparerTests.entries(40)
        _ = try XCTUnwrap(preparer.prepare(entries, appearance: appAppearance, feed: 0, priority: NewsReaderPriority(), initialSize: NewsReaderPreparerTests.size))
        made = []
        let prepared = try XCTUnwrap(preparer.prepare(entries, appearance: appAppearance, feed: 0, priority: NewsReaderPriority(), initialSize: NewsReaderPreparerTests.size))
        XCTAssertEqual(prepared.update.inserted.count, 40 - NewsReaderPreparer.firstWindow)
        XCTAssertTrue(prepared.update.inserted.allSatisfy { $0.1 is FixedRow && $0.1.height == 100 })
        XCTAssertTrue(prepared.update.updated.isEmpty)
        XCTAssertEqual(prepared.pending, 0)
        XCTAssertEqual(made.count, 40 - NewsReaderPreparer.firstWindow)
    }

    func testAnUnchangedPassReusesEveryRowAndChangesNothing() throws {
        let preparer = preparer()
        let entries = NewsReaderPreparerTests.entries(20)
        _ = try XCTUnwrap(preparer.prepare(entries, appearance: appAppearance, feed: 0, priority: NewsReaderPriority(), initialSize: NewsReaderPreparerTests.size))
        _ = try XCTUnwrap(preparer.prepare(entries, appearance: appAppearance, feed: 0, priority: NewsReaderPriority(), initialSize: NewsReaderPreparerTests.size))
        made = []
        let prepared = try XCTUnwrap(preparer.prepare(entries, appearance: appAppearance, feed: 0, priority: NewsReaderPriority(), initialSize: NewsReaderPreparerTests.size))
        XCTAssertTrue(prepared.update.inserted.isEmpty && prepared.update.updated.isEmpty && prepared.update.deleted.isEmpty)
        XCTAssertTrue(made.isEmpty)
    }

    func testASupersededPassReturnsNothing() throws {
        let generation = Atomic<Int>(value: 0)
        let preparer = NewsReaderPreparer(generation: generation, makeRow: { entry, size in
            _ = generation.modify { $0 + 1 }
            return FixedRow(size, stableId: entry.stableId, height: 100)
        })
        XCTAssertNil(preparer.prepare(NewsReaderPreparerTests.entries(20), appearance: appAppearance, feed: 0, priority: NewsReaderPriority(), initialSize: NewsReaderPreparerTests.size))
    }
}

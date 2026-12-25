import Colors
import Foundation
import LoomCore
import XCTest
import Postbox
import SwiftSignalKit
@testable import TelegramCore
@testable import ChatHistoryRules

final class ChatHistoryRulesTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
    private let groupId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(77))

    private func msgId(_ id: Int32) -> MessageId { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id) }

    func testSyntaxKeyIncludesContentAndEveryThemeField() {
        let id = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 2)
        let font = LoomFont.systemFont(ofSize: 13)
        let differentFont = LoomFont.systemFont(ofSize: 14)
        func key(code: String = "x", dark: Bool = false, color: PlatformColor = .black, text: LoomFont? = nil, italic: LoomFont? = nil, medium: LoomFont? = nil) -> CodeSyntaxKey {
            let theme = CodeSyntaxThemeKey(dark: dark, textColor: color, textFont: text ?? font, italicFont: italic ?? font, mediumFont: medium ?? font)
            return CodeSyntaxKey(messageId: id, range: NSRange(location: 0, length: 1), language: "swift", code: code, theme: theme)
        }
        let original = key()
        XCTAssertEqual(original, key())
        for other in [key(code: "y"), key(dark: true), key(color: .white), key(text: differentFont), key(italic: differentFont), key(medium: differentFont)] {
            XCTAssertNotEqual(original, other)
        }
    }

    func testHistoryDaysMatchCalendarWhenCrossingMidnightInEitherDirection() throws {
        let calendar = Calendar.current
        var lookup = ChatHistoryDayLookup()
        for day in 0 ..< 370 {
            let date = Date(timeIntervalSince1970: 1_704_067_200 + Double(day) * 86_400)
            let interval = try XCTUnwrap(calendar.dateInterval(of: .day, for: date))
            let start = Int32(interval.start.timeIntervalSince1970)
            let end = Int32(interval.end.timeIntervalSince1970)
            for timestamp in [start, end - 1, end, end - 1, start - 1, start] {
                let sample = Date(timeIntervalSince1970: TimeInterval(timestamp))
                XCTAssertEqual(lookup.id(for: timestamp), Int64(calendar.startOfDay(for: sample).timeIntervalSince1970))
            }
        }
    }

    func testListAuthorsDifferByTheSignatureOfAnAnonymousAdmin() {
        let accountId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(10))
        let groupPeer = TelegramChannel(id: groupId, accessHash: nil, title: "G", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        func message(_ id: Int32, signature: String) -> Message {
            Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: groupPeer, text: "comment", attributes: [AuthorSignatureMessageAttribute(signature: signature)], media: [], peers: SimpleDictionary([groupId: groupPeer]), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        let a1 = message(1, signature: "One")
        let a2 = message(2, signature: "One")
        let a3 = message(3, signature: "Two")
        XCTAssertTrue(isSameListAuthor(upper: a1, lower: a2, accountPeerId: accountId))
        XCTAssertFalse(isSameListAuthor(upper: a1, lower: a3, accountPeerId: accountId))
    }

    func testMediaMonthsAreOrdered() {
        let jan1: Int32 = 1_704_110_400
        let jan20: Int32 = 1_705_752_000
        let feb10: Int32 = 1_707_566_400
        XCTAssertEqual(mediaDateId(for: jan1), mediaDateId(for: jan20))
        XCTAssertLessThan(mediaDateId(for: jan20), mediaDateId(for: feb10))
    }

    func testSyntaxCacheDropsTheOldestEntry() {
        let theme = CodeSyntaxThemeKey(dark: false, textColor: .black, textFont: .systemFont(ofSize: 13), italicFont: .systemFont(ofSize: 13), mediumFont: .systemFont(ofSize: 13))
        var cache = CodeSyntaxCache(maximumCount: 2, maximumBytes: 10_000)
        let k1 = CodeSyntaxKey(messageId: msgId(1), range: NSRange(location: 0, length: 3), language: "swift", code: "abc", theme: theme)
        let k2 = CodeSyntaxKey(messageId: msgId(2), range: NSRange(location: 0, length: 3), language: "swift", code: "def", theme: theme)
        let k3 = CodeSyntaxKey(messageId: msgId(3), range: NSRange(location: 0, length: 3), language: "swift", code: "ghi", theme: theme)
        let r = CodeSyntaxResult(highlight: ("abc", []))
        cache.insert(r, for: k1)
        cache.insert(r, for: k2)
        XCTAssertTrue(cache.touch(k1))
        cache.insert(r, for: k3)
        XCTAssertNotNil(cache.values[k1])
        XCTAssertNil(cache.values[k2])
        XCTAssertNotNil(cache.values[k3])
        cache.insert(CodeSyntaxResult(highlight: nil), for: k1)
        XCTAssertNil(cache.values[k1])
    }

    func testPendingRemovalCanBeUndoneUntilTheNextOne() {
        let removals = PendingChatRemovals()
        var committed: [PeerId] = []
        var hidden: Set<PeerId> = []
        let disp = removals.hiddenPeerIds.start(next: { hidden = $0 })
        removals.schedule(peerId: peerId, text: "Deleting") { committed.append(self.peerId); return .complete() }
        XCTAssertEqual(hidden, [peerId])
        removals.undo()
        XCTAssertTrue(hidden.isEmpty)
        XCTAssertTrue(committed.isEmpty)
        removals.schedule(peerId: peerId, text: "First") { committed.append(self.peerId); return .complete() }
        removals.schedule(peerId: groupId, text: "Second") { committed.append(self.groupId); return .complete() }
        XCTAssertEqual(committed, [peerId])
        removals.undo()
        disp.dispose()
    }
}

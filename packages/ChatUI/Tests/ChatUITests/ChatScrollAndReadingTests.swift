import AppKit
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramContext
import XCTest
@testable import ChatUI

final class ChatScrollAndReadingTests: XCTestCase {
    private let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(77))

    private func makeMessage(id: Int32, timestamp: Int32 = 1_800_000_000, attributes: [MessageAttribute] = [], media: [Media] = []) -> Message {
        makeChatTestMessage(stableId: UInt32(id), id: MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: id), timestamp: timestamp, flags: [.Incoming], text: "hello", attributes: attributes, media: media)
    }

    func testForumCounterScopesAutoremoveDeleteMatchAndVisibleScanner() {
        let forum = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(88))
        func topic(_ id: Int64, isForum: Bool = true) -> ChatLocation {
            .thread(ChatReplyThreadMessage(peerId: forum, threadId: id, channelMessageId: nil, isChannelPost: false, isForumPost: isForum, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false))
        }
        let scopes = [topic(1), .peer(forum), topic(42), topic(Message.newTopicThreadId), topic(42, isForum: false)].map { visibleMessageCounterThreads(for: $0) }
        XCTAssertTrue(scopes.map { $0.map(\.threadId) } == [[nil, 1], [nil], [nil, 42], [], []] && scopes.joined().allSatisfy { $0.peerId == forum })

        let mode = ChatMode.thread(mode: .topic(origin: MessageId(peerId: forum, namespace: Namespaces.Message.Cloud, id: 1)))
        XCTAssertEqual(ChatReadingHelpers.interactiveReadingKey(mode: mode, location: topic(1)), .init(peerId: forum, threadId: 1))
        XCTAssertEqual(ChatReadingHelpers.interactiveReadingKey(mode: .history, location: topic(42)), .init(peerId: forum, threadId: 42))
        XCTAssertEqual(ChatReadingHelpers.interactiveReadingKey(mode: .history, location: .peer(forum)), .init(peerId: forum, threadId: nil))
        XCTAssertNil(ChatReadingHelpers.interactiveReadingKey(mode: .preview, location: topic(1)))
        XCTAssertNil(ChatReadingHelpers.interactiveReadingKey(mode: mode, location: topic(Message.newTopicThreadId)))
        XCTAssertNil(ChatReadingHelpers.interactiveReadingKey(mode: mode, location: topic(42, isForum: false)))

        for (begin, timeout, now, expired) in [(Int32.max - 10, Int32(3600), Int32(1_800_000_000), false), (.min, 0, .min, false), (.min, 0, .min + 1, true), (1000, 59, 1060, true), (1000, 60, 1060, false)] {
            XCTAssertEqual(ChatReadingHelpers.isAutoremoveExpired(countdownBeginTime: begin, timeout: timeout, currentTimestamp: now), expired)
        }

        let m1 = MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: 1), m2 = MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: 2), m3 = MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: 3)
        let first1 = ChatHistoryEntryId.message(makeMessage(id: 1))
        var expired = Set<ChatHistoryEntryId>()
        ChatReadingHelpers.matchInteractivelyDeletedStableIds(candidates: [(first1, m1), (.message(makeMessage(id: 101)), m1), (.message(makeMessage(id: 2)), m2)], deletedIds: [m1, m3], into: &expired)
        XCTAssertEqual(expired, [first1])

        let replyId = MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: 9), adData = Data([0xAA, 0xBB])
        let poll = TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 1), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Q", textEntities: [], options: [], correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: true, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        let msg = makeMessage(id: 10, attributes: [
            ContentRequiresValidationMessageAttribute(), ReplyStoryAttribute(storyId: StoryId(peerId: groupId, id: 3)),
            FactCheckMessageAttribute(content: .Pending, hash: 0), ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false),
            ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [], recentPeers: [.init(value: .builtin("👍"), isLarge: false, isUnseen: true, isMy: false, peerId: groupId, timestamp: 1)], topPeers: []),
            AdMessageAttribute(opaqueId: adData, messageType: .sponsored, url: "", buttonText: "", sponsorInfo: nil, additionalInfo: nil, canReport: false, hasContentMedia: false, minDisplayDuration: 0, maxDisplayDuration: 0),
            ViewCountMessageAttribute(count: 42), ReplyMessageAttribute(messageId: replyId, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
        ], media: [poll])
        let vis = ChatScrollVisibleScanner.scanVisibleMessage(msg, nowTimestamp: 1_800_000_010), buf = ChatScrollVisibleScanner.scanBufferedMessage(msg)
        XCTAssertTrue(vis.contentRequiredValidation && vis.storiesRequiredValidation && vis.factCheckRequired && vis.hasUnseenPersonalMention && vis.unseenReactionOrVoteCount == 2 && vis.adOpaqueId == adData)
        XCTAssertTrue(buf.hasViewCount && !buf.isUnsupportedMedia && buf.hasPollMedia && buf.replyMessageId == replyId)
        XCTAssertTrue(ChatScrollVisibleScanner.scanVisibleMessage(makeMessage(id: 11, timestamp: Int32.max - 5, media: [TelegramMediaMap(latitude: 1, longitude: 2, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: Int32.max)]), nowTimestamp: 1_800_000_010).hasLiveLocation)
    }
}

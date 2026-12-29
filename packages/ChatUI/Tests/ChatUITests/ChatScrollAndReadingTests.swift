import Foundation
import ChatModeTypes
import TelegramCore
import TelegramContext
import XCTest
@testable import ChatUI

final class ChatScrollAndReadingTests: XCTestCase {
    private let groupId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(77))

    private func makeMessage(id: Int32, timestamp: Int32 = 1_800_000_000, attributes: [EngineMessage.Attribute] = [], media: [EngineRawMedia] = []) -> EngineRawMessage {
        makeChatTestMessage(stableId: UInt32(id), id: EngineMessage.Id(peerId: groupId, namespace: Namespaces.Message.Cloud, id: id), timestamp: timestamp, flags: [.Incoming], text: "hello", attributes: attributes, media: media)
    }

    func testForumCounterScopesAutoremoveAndVisibleScanner() {
        let forum = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(88))
        func topic(_ id: Int64, isForum: Bool = true) -> ChatLocation {
            .thread(ChatReplyThreadMessage(peerId: forum, threadId: id, channelMessageId: nil, isChannelPost: false, isForumPost: isForum, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false))
        }
        let scopes = [topic(1), .peer(forum), topic(42), topic(EngineRawMessage.newTopicThreadId), topic(42, isForum: false)].map { visibleMessageCounterThreads(for: $0) }
        XCTAssertTrue(scopes.map { $0.map(\.threadId) } == [[nil, 1], [nil], [nil, 42], [], []] && scopes.joined().allSatisfy { $0.peerId == forum })

        let mode = ChatMode.thread(mode: .topic(origin: EngineMessage.Id(peerId: forum, namespace: Namespaces.Message.Cloud, id: 1)))
        XCTAssertEqual(ChatReadingHelpers.interactiveReadingKey(mode: mode, location: topic(1)), .init(peerId: forum, threadId: 1))
        XCTAssertEqual(ChatReadingHelpers.interactiveReadingKey(mode: .history, location: topic(42)), .init(peerId: forum, threadId: 42))
        XCTAssertEqual(ChatReadingHelpers.interactiveReadingKey(mode: .history, location: .peer(forum)), .init(peerId: forum, threadId: nil))
        XCTAssertNil(ChatReadingHelpers.interactiveReadingKey(mode: .preview, location: topic(1)))
        XCTAssertNil(ChatReadingHelpers.interactiveReadingKey(mode: mode, location: topic(EngineRawMessage.newTopicThreadId)))
        XCTAssertNil(ChatReadingHelpers.interactiveReadingKey(mode: mode, location: topic(42, isForum: false)))

        for (begin, timeout, now, isRemoved) in [(Int32.max - 10, Int32(3600), Int32(1_800_000_000), false), (.min, 0, .min, false), (.min, 0, .min + 1, true), (1000, 59, 1060, true), (1000, 60, 1060, false), (nil, 1, 1060, false)] {
            XCTAssertEqual(EngineMessage(makeMessage(id: 1, attributes: [AutoremoveTimeoutMessageAttribute(timeout: timeout, countdownBeginTime: begin)])).isAutoremoved(at: now), isRemoved)
        }
        XCTAssertTrue(EngineMessage(makeMessage(id: 1, attributes: [AutoremoveTimeoutMessageAttribute(timeout: 60, countdownBeginTime: 1000)])).isAutoremoved(at: 1060, includingDeadline: true))
        XCTAssertFalse(EngineMessage(makeMessage(id: 1)).isAutoremoved(at: .max))

        let poll = TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: 1), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Q", textEntities: [], options: [], correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: true, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        let msg = makeMessage(id: 10, attributes: [
            ContentRequiresValidationMessageAttribute(), ReplyStoryAttribute(storyId: EngineStoryId(peerId: groupId, id: 3)),
            FactCheckMessageAttribute(content: .Pending, hash: 0), ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false),
            ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [], recentPeers: [.init(value: .builtin("👍"), isLarge: false, isUnseen: true, isMy: false, peerId: groupId, timestamp: 1)], topPeers: []),
            ViewCountMessageAttribute(count: 42)], media: [poll])
        XCTAssertEqual(msg.needsNearby, [.views, .reactions])
        XCTAssertEqual(msg.needsWhenVisible(at: 1_800_000_010), [.supportedMedia, .stories, .factCheck, .seenMention, .seenReaction])
        let live = makeMessage(id: 11, timestamp: Int32.max - 5, media: [TelegramMediaMap(latitude: 1, longitude: 2, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: Int32.max)])
        XCTAssertEqual(live.needsWhenVisible(at: 1_800_000_010), [.liveLocation])
    }
}

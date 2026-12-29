import XCTest
import TelegramCore
import TelegramContext
import ChatCore
@testable import ChatHistoryModel
@testable import ChatUI

func makeChatTestTopic(_ peerId: EnginePeer.Id, _ id: Int64, forum: Bool = true) -> ChatLocation {
    return .thread(ChatReplyThreadMessage(peerId: peerId, threadId: id, channelMessageId: nil, isChannelPost: false, isForumPost: forum, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false))
}

final class ChatHistoryAwaitsMessagesTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(100))

    private func message(_ action: TelegramMediaActionType? = nil, replyingTo target: EngineRawMessage? = nil, in peerId: EnginePeer.Id? = nil, threadId: Int64 = 1, bot: TelegramUser? = nil) -> EngineRawMessage {
        var associated = EngineSimpleDictionary<EngineMessage.Id, EngineRawMessage>()
        if let target { associated[target.id] = target }
        let id: Int32 = target == nil && bot == nil ? 1 : 2
        let messageId = EngineMessage.Id(peerId: bot?.id ?? peerId ?? self.peerId, namespace: Namespaces.Message.Cloud, id: id)
        let peers = bot.map { EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>([$0.id: $0]) } ?? EngineSimpleDictionary()
        return makeChatTestMessage(stableId: UInt32(id), id: messageId, threadId: threadId, timestamp: 0, flags: [.Incoming], text: action == nil ? "Message" : "", media: action.map { [TelegramMediaAction(action: $0)] } ?? [], peers: peers, associatedMessages: associated, associatedMessageIds: target.map { [$0.id] } ?? [])
    }

    func testOverviewHidesImplicitTopicCreationRepliesAndPreservesQuotes() {
        let root = message(.topicCreated(title: "Topic", iconColor: 0, iconFileId: nil))
        let reply = message(replyingTo: root)
        let implicit = ReplyMessageAttribute(messageId: root.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
        let quoted = ReplyMessageAttribute(messageId: root.id, threadMessageId: nil, quote: nil, isQuote: true, innerSubject: nil)
        XCTAssertTrue(ChatMessageEligibility.hidesReply(to: implicit, in: EngineMessage(reply), threadId: nil))
        XCTAssertFalse(ChatMessageEligibility.hidesReply(to: quoted, in: EngineMessage(reply), threadId: nil))
        XCTAssertFalse(ChatMessageEligibility.hidesReply(to: implicit, in: EngineMessage(message(replyingTo: message())), threadId: nil))
        XCTAssertFalse(ChatMessageEligibility.hidesReply(to: implicit, in: EngineMessage(message()), threadId: nil))
        XCTAssertFalse(ChatMessageEligibility.hidesReply(to: implicit, in: EngineMessage(message(replyingTo: root, threadId: 3)), threadId: nil))
        let otherChat = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(200))
        XCTAssertFalse(ChatMessageEligibility.hidesReply(to: implicit, in: EngineMessage(message(replyingTo: root, in: otherChat)), threadId: nil))
    }

    func testPrivateBotHidesImplicitThreadIdReplyWithoutResolvedTopicService() {
        let forum = bot(forum: true)
        let topicTarget = EngineMessage.Id(peerId: forum.id, namespace: Namespaces.Message.Cloud, id: 3)
        let implicit = ReplyMessageAttribute(messageId: topicTarget, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
        let reply = EngineMessage(message(threadId: 3, bot: forum))
        XCTAssertTrue(ChatMessageEligibility.hidesReply(to: implicit, in: reply, threadId: nil))
        XCTAssertTrue(ChatMessageEligibility.hidesReply(to: implicit, in: reply, threadId: 4))
        XCTAssertFalse(ChatMessageEligibility.hidesReply(to: implicit, in: EngineMessage(message(threadId: 3, bot: bot(forum: false))), threadId: nil))
        XCTAssertFalse(ChatMessageEligibility.hidesReply(to: ReplyMessageAttribute(messageId: topicTarget, threadMessageId: nil, quote: nil, isQuote: true, innerSubject: nil), in: reply, threadId: nil))
        XCTAssertFalse(ChatMessageEligibility.hidesReply(to: implicit, in: EngineMessage(message(threadId: 1, bot: forum)), threadId: nil))
    }

    private func view(_ messages: [EngineRawMessage], loading: Bool = false, earlier: Bool = false, later: Bool = false) -> EngineRawMessageHistoryView {
        return EngineRawMessageHistoryView(tag: nil, namespaces: .all, entries: messages.map { EngineRawMessageHistoryEntry(message: $0, isRead: false, location: nil, monthLocation: nil, attributes: EngineRawMutableMessageHistoryEntryAttributes(authorIsContact: false)) }, holeEarlier: earlier, holeLater: later, isLoading: loading)
    }

    private func channel(mono: Bool) -> TelegramChannel {
        return TelegramChannel(id: peerId, accessHash: nil, title: "Forum", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: mono ? [.isMonoforum] : [.isForum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func bot(forum: Bool) -> TelegramUser {
        return TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(200)), accessHash: nil, firstName: "Bot", lastName: nil, username: nil, phone: nil, photo: [], botInfo: BotUserInfo(flags: forum ? [.hasForum] : [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    func testColdForumRootWaitsOnlyWhileHoleRemains() {
        let root = message(.topicCreated(title: "Topic", iconColor: 0, iconFileId: nil))
        for holes in [(true, false), (false, true), (true, true)] {
            XCTAssertTrue(chatHistoryViewAwaitsMessages(view([root], earlier: holes.0, later: holes.1), location: makeChatTestTopic(peerId, 1), peer: channel(mono: false)))
        }
        XCTAssertFalse(chatHistoryViewAwaitsMessages(view([root]), location: makeChatTestTopic(peerId, 1), peer: channel(mono: false)))
        XCTAssertFalse(chatHistoryViewAwaitsMessages(view([root, message()], earlier: true), location: makeChatTestTopic(peerId, 1), peer: channel(mono: false)))
    }

    func testMonoforumAndForumBotGroupCreatedRootsUseSameFilter() {
        let root = message(.groupCreated(title: "Topic"))
        for (peer, matches) in [(channel(mono: true) as EngineRawPeer, true), (bot(forum: true) as EngineRawPeer, true), (channel(mono: false) as EngineRawPeer, false), (bot(forum: false) as EngineRawPeer, false)] {
            XCTAssertEqual(chatHistoryMessageIsUndisplayedForumRoot(root, location: makeChatTestTopic(peerId, 1), peer: peer), matches)
            XCTAssertEqual(chatHistoryViewAwaitsMessages(view([root], later: true), location: makeChatTestTopic(peerId, 1), peer: peer), matches)
        }
    }

    func testDustRequiresACompleteClear() {
        let input = ChatHistoryLocationInput(content: .Initial(count: 1, scrollPosition: nil), chatLocation: makeChatTestTopic(peerId, 1), tag: nil, id: 0)
        let wrap: (EngineRawMessageHistoryView) -> ChatHistoryView = { ChatHistoryView(originalView: $0, filteredEntries: [], theme: theme, locationInput: input) }
        XCTAssertTrue([view([]), view([message(.historyCleared)])].map(wrap).allSatisfy(ChatReadingHelpers.isCleared))
        XCTAssertFalse([view([], loading: true), view([], earlier: true), view([], later: true), view([message()]), view([message(.historyCleared), message()])].map(wrap).contains(where: ChatReadingHelpers.isCleared))
    }

    func testOrdinaryEmptyChatsAndCommentThreadsNeverWaitOnPersistentHole() {
        let root = message(.topicCreated(title: "Topic", iconColor: 0, iconFileId: nil))
        for location in [ChatLocation.peer(peerId), makeChatTestTopic(peerId, 1, forum: false)] {
            XCTAssertFalse(chatHistoryViewAwaitsMessages(view([root], earlier: true), location: location, peer: channel(mono: false)))
            XCTAssertFalse(chatHistoryViewAwaitsMessages(view([], earlier: true), location: location, peer: channel(mono: false)))
        }
        XCTAssertFalse(chatHistoryViewAwaitsMessages(view([], earlier: true), location: makeChatTestTopic(peerId, 1), peer: channel(mono: false)))
        XCTAssertFalse(chatHistoryViewAwaitsMessages(view([message()], earlier: true), location: makeChatTestTopic(peerId, 1), peer: channel(mono: false)))
    }

    func testExplicitLoadingAlwaysRemainsLoading() {
        XCTAssertTrue(chatHistoryViewAwaitsMessages(view([], loading: true), location: .peer(peerId), peer: nil))
        XCTAssertTrue(chatHistoryViewAwaitsMessages(view([message()], loading: true), location: makeChatTestTopic(peerId, 1, forum: false), peer: nil))
    }
}

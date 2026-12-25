import ChatPermissions
import Postbox
import TelegramCore
import XCTest

final class WritingRightsTests: XCTestCase {
    private func topic(isClosed: Bool = true, isMine: Bool = false) -> MessageHistoryThreadData {
        MessageHistoryThreadData(creationDate: 0, isOwnedByMe: isMine, author: friend.id, info: .init(title: "Topic", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: isClosed, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
    }

    private func forum(_ rights: TelegramChatAdminRightsFlags? = nil, banned: TelegramChatBannedRightsFlags = []) -> TelegramChannel {
        testChannel(rights, info: .group(.init(flags: [])), banned: banned)
    }

    func testAClosedTopicTakesMessagesOfItsAuthorAndOfWhoManagesTopics() {
        for (rights, canWrite) in [(nil, false), (.canDeleteMessages, false), (.canManageTopics, true)] as [(TelegramChatAdminRightsFlags?, Bool)] {
            XCTAssertEqual(forum(rights).canSendMessage(threadData: topic()), canWrite)
            XCTAssertEqual(forum(rights).canSendMessage(true, threadData: topic()), canWrite)
            XCTAssertTrue(forum(rights).canSendMessage(threadData: topic(isMine: true)))
            XCTAssertTrue(forum(rights).canSendMessage(threadData: topic(isClosed: false)))
            XCTAssertTrue(forum(rights).canSendMessage())
        }
        XCTAssertFalse(forum(banned: .banSendText).canSendMessage(threadData: topic(isMine: true)))
    }

    func testRepliesAndVerificationCodesAreOnlyRead() {
        XCTAssertFalse(testUser(1271266957).canSendMessage())
        XCTAssertFalse(testUser(489000).canSendMessage())
        XCTAssertTrue(testUser(777000).canSendMessage())
    }

    func testAGroupIsWrittenByMembersAndItsCommentsAlsoByGuests() {
        for (status, inChat, inComments) in [(.member, true, true), (.left, false, true), (.kicked, false, false)] as [(TelegramChannelParticipationStatus, Bool, Bool)] {
            XCTAssertEqual(testChannel(nil, info: .group(.init(flags: [])), status: status).canSendMessage(), inChat)
            XCTAssertEqual(testChannel(nil, info: .group(.init(flags: [])), status: status).canSendMessage(true), inComments)
            XCTAssertFalse(testChannel(nil, info: .group(.init(flags: [])), banned: .banSendText, status: status).canSendMessage(true))
        }
        for (state, canWrite) in [(.active, true), (.handshake, false), (.terminated, false)] as [(SecretChatEmbeddedPeerState, Bool)] {
            let chat = TelegramSecretChat(id: PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(5)), creationDate: 0, regularPeerId: friend.id, accessHash: 0, role: .creator, embeddedState: state, messageAutoremoveTimeout: nil)
            XCTAssertEqual(chat.canSendMessage(), canWrite)
        }
    }

    func testBoostsLiftTheLimitsOnlyWhenThereAreEnough() {
        func boosts(_ required: Int32?, _ applied: Int32?) -> CachedChannelData { CachedChannelData().withUpdatedBoostsToUnrestrict(required).withUpdatedAppliedBoosts(applied) }
        for (required, applied, missing) in [(nil, 1, nil), (0, 1, nil), (4, nil, 4), (4, 1, 3), (4, 4, 0), (4, 6, 0)] as [(Int32?, Int32?, Int32?)] {
            XCTAssertEqual(ChatBoosts(boosts(required, applied))?.missing, missing)
            XCTAssertEqual(canBypassChatRestrictions(boosts(required, applied)), missing == 0)
        }
        XCTAssertNil(ChatBoosts(nil))
    }
}

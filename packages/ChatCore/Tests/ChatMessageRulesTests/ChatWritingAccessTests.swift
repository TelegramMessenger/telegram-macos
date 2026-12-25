import ChatMessageRules
import Postbox
import TelegramCore
import XCTest

final class ChatWritingAccessTests: XCTestCase {
    private let silent: TelegramChatBannedRightsFlags = [.banSendText, .banSendInstantVideos, .banSendVoice, .banSendPhotos, .banSendVideos, .banSendStickers, .banSendGifs, .banSendPolls,
                                                         .banSendFiles, .banSendInline, .banSendMusic]
    private let broadcast = TelegramChannelInfo.broadcast(.init(flags: []))

    private func channel(_ info: TelegramChannelInfo = .group(.init(flags: [])), _ flags: TelegramChannelFlags = [], _ status: TelegramChannelParticipationStatus = .member,
                         rights: TelegramChatAdminRightsFlags? = nil, banned: TelegramChatBannedRightsFlags = [], personal: TelegramChatBannedRightsFlags = []) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3)), accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 0,
                        participationStatus: status, info: info, flags: flags, restrictionInfo: nil, adminRights: rights.map { TelegramChatAdminRights(rights: $0) },
                        bannedRights: TelegramChatBannedRights(flags: personal, untilDate: Int32.max), defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: Int32.max), usernames: [],
                        storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                        subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func group(_ membership: TelegramGroupMembership = .Member, _ role: TelegramGroupRole = .member, banned: TelegramChatBannedRightsFlags = []) -> TelegramGroup {
        TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(4)), title: "Group", photo: [], participantCount: 10, role: role, membership: membership, flags: [],
                      defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: Int32.max), migrationReference: nil, creationDate: 0, version: 0)
    }

    private func user(_ id: Int64) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
                     restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                     subscriberCount: nil, verificationIconFileId: nil)
    }

    private func secret(_ state: SecretChatEmbeddedPeerState) -> TelegramSecretChat {
        TelegramSecretChat(id: PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(5)), creationDate: 0, regularPeerId: user(5).id, accessHash: 0, role: .creator, embeddedState: state,
                           messageAutoremoveTimeout: nil)
    }

    private func topic(isClosed: Bool = true, isMine: Bool = false) -> MessageHistoryThreadData {
        MessageHistoryThreadData(creationDate: 0, isOwnedByMe: isMine, author: user(5).id, info: .init(title: "Topic", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false,
                                 maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: isClosed, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
    }

    private func reply(in peer: PeerId, closed: Bool?) -> Message {
        Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0,
                flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [], peers: SimpleDictionary(),
                associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                associatedThreadInfo: closed.map { .init(title: "Topic", icon: nil, iconColor: 0, isClosed: $0) }, associatedStories: [:])
    }

    private func panel(_ peer: Peer?, _ place: ChatWritingAccess.Place = .chat, _ change: (inout ChatWritingAccess) -> Void = { _ in }) -> ChatWritingPanel {
        var access = ChatWritingAccess(place: place)
        change(&access)
        return access.panel(for: peer)
    }

    func testAClosedTopicIsOpenForWhoManagesTopicsAndForItsAuthor() {
        func inTopic(_ peer: TelegramChannel, isMine: Bool = false, isClosed: Bool = true) -> ChatWritingPanel { panel(peer, .topic) { $0.topic = topic(isClosed: isClosed, isMine: isMine) } }
        XCTAssertEqual(inTopic(channel(flags: .isForum)), .refused(.topicClosed))
        XCTAssertEqual(inTopic(channel(flags: .isForum, rights: .canDeleteMessages)), .refused(.topicClosed))
        XCTAssertEqual(inTopic(channel(flags: .isForum, rights: .canManageTopics)), .field)
        XCTAssertEqual(inTopic(channel(flags: [.isForum, .isCreator])), .field)
        XCTAssertEqual(inTopic(channel(flags: .isForum), isMine: true), .field)
        XCTAssertEqual(inTopic(channel(flags: .isForum), isClosed: false), .field)
        XCTAssertEqual(inTopic(channel(flags: .isForum, status: .left)), .join(byRequest: false))
        XCTAssertEqual(inTopic(channel(flags: .isForum, status: .kicked)), .delete)
        XCTAssertEqual(panel(channel(flags: .isForum), .other) { $0.topic = topic() }, .field)
    }

    private func channel(flags: TelegramChannelFlags, status: TelegramChannelParticipationStatus = .member, rights: TelegramChatAdminRightsFlags? = nil,
                         banned: TelegramChatBannedRightsFlags = []) -> TelegramChannel {
        channel(.group(.init(flags: [])), flags, status, rights: rights, banned: banned)
    }

    func testOutsideTheTopicsOfAForum() {
        let member = channel(flags: .isForum), manager = channel(flags: .isForum, rights: .canManageTopics)
        func outside(_ peer: TelegramChannel, general: Bool, reply closed: Bool?, elsewhere: Bool = false) -> ChatWritingPanel {
            panel(peer) {
                $0.isGeneralTopicClosed = general
                $0.replyMessage = closed.map { reply(in: elsewhere ? user(5).id : peer.id, closed: $0) }
                $0.replyId = $0.replyMessage?.id
            }
        }
        XCTAssertEqual(outside(member, general: false, reply: nil), .field)
        XCTAssertEqual(outside(member, general: true, reply: nil), .refused(.generalTopicClosed))
        XCTAssertEqual(outside(member, general: true, reply: false), .field)
        XCTAssertEqual(outside(member, general: false, reply: true), .refused(.topicClosed))
        XCTAssertEqual(outside(member, general: true, reply: false, elsewhere: true), .refused(.generalTopicClosed))
        XCTAssertEqual(outside(channel(flags: .isForum, rights: .canDeleteMessages), general: true, reply: nil), .refused(.generalTopicClosed))
        XCTAssertEqual(outside(manager, general: true, reply: true), .field)
        XCTAssertEqual(outside(channel(flags: .isForum, status: .left), general: true, reply: nil), .join(byRequest: false))
    }

    func testDirectMessagesOfAChannelAskForAnAnswerOnlyFromWhoMayAnswer() {
        XCTAssertEqual(panel(channel(flags: .isMonoforum, rights: .canManageDirect)), .refused(.onlyAnswers))
        XCTAssertEqual(panel(channel(flags: [.isMonoforum, .isCreator])), .refused(.onlyAnswers))
        XCTAssertEqual(panel(channel(flags: .isMonoforum, rights: .canDeleteMessages)), .field)
        XCTAssertEqual(panel(channel(flags: .isMonoforum)), .field)
        XCTAssertEqual(panel(channel(flags: .isMonoforum, banned: silent)), .refused(.nothingAllowed))
        XCTAssertEqual(panel(channel(flags: .isMonoforum, status: .left)), .field)
        XCTAssertEqual(panel(channel(flags: .isMonoforum, rights: .canManageDirect)) { $0.replyMessage = reply(in: channel(flags: []).id, closed: nil) }, .field)
        XCTAssertEqual(panel(channel(flags: .isMonoforum, rights: .canManageDirect), .other), .field)
    }

    func testAGroupIsJoinedByRequestWhenItsAdminsApproveMembers() {
        for place in [ChatWritingAccess.Place.chat, .topic] {
            XCTAssertEqual(panel(channel(flags: .requestToJoin, status: .left), place), .join(byRequest: true))
            XCTAssertEqual(panel(channel(flags: [], status: .left), place), .join(byRequest: false))
        }
        XCTAssertEqual(panel(channel(flags: [.requestToJoin, .joinToSend], status: .left), .comments), .join(byRequest: true))
        XCTAssertEqual(panel(channel(flags: .joinToSend, status: .left), .comments), .join(byRequest: false))
        XCTAssertEqual(panel(channel(flags: .requestToJoin, status: .left), .comments), .field)
        XCTAssertEqual(panel(channel(flags: [.requestToJoin, .isGigagroup], status: .left)), .join(byRequest: true))
        XCTAssertEqual(panel(channel(flags: .requestToJoin)), .field)
    }

    func testABroadcastGroup() {
        XCTAssertEqual(panel(channel(flags: .isGigagroup)), .notifications(hasInfo: true))
        XCTAssertEqual(panel(channel(flags: .isGigagroup, status: .kicked)), .delete)
        XCTAssertEqual(panel(channel(flags: .isGigagroup, status: .left)), .join(byRequest: false))
        XCTAssertEqual(panel(channel(flags: .isGigagroup, rights: .canDeleteMessages)), .field)
        XCTAssertEqual(panel(channel(flags: [.isGigagroup, .isCreator])), .field)
    }

    func testCommentsWithoutJoiningFollowTheRightsOfTheGroup() {
        let guest = channel(flags: [], status: .left, banned: silent), member = channel(flags: [], banned: silent)
        for peer in [guest, member] {
            XCTAssertEqual(panel(peer, .comments), .refused(.nothingAllowed))
            XCTAssertEqual(panel(peer, .comments) { $0.cachedData = boosts(2) }, .boost(2))
            XCTAssertEqual(panel(peer, .comments) { $0.cachedData = boosts(2, applied: 2) }, .field)
        }
        XCTAssertEqual(panel(channel(flags: [], status: .left, banned: silent.subtracting(.banSendVoice)), .comments), .field)
        XCTAssertEqual(panel(channel(flags: [], status: .left), .comments), .field)
        XCTAssertEqual(panel(channel(flags: [], status: .kicked), .comments), .refused(.commentsBlocked))
        XCTAssertEqual(panel(channel(flags: [], rights: .canDeleteMessages, banned: silent), .comments), .field)
    }

    private func boosts(_ required: Int32, applied: Int32? = nil) -> CachedChannelData {
        CachedChannelData().withUpdatedBoostsToUnrestrict(required).withUpdatedAppliedBoosts(applied)
    }

    func testRightsOfASupergroup() {
        XCTAssertEqual(panel(channel()), .field)
        XCTAssertEqual(panel(channel(banned: silent)), .refused(.nothingAllowed))
        XCTAssertEqual(panel(channel(personal: silent)), .refused(.nothingAllowed))
        XCTAssertEqual(panel(channel(banned: .banSendText, personal: silent.subtracting(.banSendText))), .refused(.nothingAllowed))
        XCTAssertEqual(panel(channel(personal: silent)) { $0.cachedData = boosts(2) }, .refused(.nothingAllowed))
        XCTAssertEqual(panel(channel(banned: silent)) { $0.cachedData = boosts(3, applied: 2) }, .boost(3))
        XCTAssertEqual(panel(channel(banned: silent)) { $0.cachedData = boosts(3, applied: 4) }, .field)
        XCTAssertEqual(panel(channel(banned: silent)) { $0.cachedData = boosts(0) }, .refused(.nothingAllowed))
        XCTAssertEqual(panel(channel(flags: [], status: .kicked)), .delete)
    }

    func testAChannelIsReadByItsSubscribersAndWrittenByWhoMayPost() {
        XCTAssertEqual(panel(channel(broadcast)), .channel(isMember: true))
        XCTAssertEqual(panel(channel(broadcast, rights: .canDeleteMessages)), .channel(isMember: true))
        XCTAssertEqual(panel(channel(broadcast, rights: .canPostMessages)), .field)
        XCTAssertEqual(panel(channel(broadcast, .isCreator)), .field)
        XCTAssertEqual(panel(channel(broadcast, [], .left)), .channel(isMember: false))
        XCTAssertEqual(panel(channel(broadcast, [], .kicked)), .delete)
        XCTAssertEqual(panel(channel(broadcast), .comments), .field)
    }

    func testPeopleGroupsAndSecretChats() {
        XCTAssertEqual(panel(user(5)), .field)
        XCTAssertEqual(panel(user(5)) { $0.isBlocked = true }, .unblock)
        XCTAssertEqual(panel(user(5)) { $0.needsPremium = true }, .premiumOnly)
        XCTAssertEqual(panel(user(5)) { ($0.needsPremium, $0.isBlocked) = (true, true) }, .premiumOnly)
        XCTAssertEqual(panel(user(1271266957)) { $0.isBlocked = true }, .notifications(hasInfo: false))
        XCTAssertEqual(panel(user(489000)), .notifications(hasInfo: false))
        XCTAssertEqual(panel(user(777000)), .field)
        XCTAssertEqual(panel(nil), .field)

        XCTAssertEqual(panel(group()), .field)
        XCTAssertEqual(panel(group(.Left)), .returnToGroup)
        XCTAssertEqual(panel(group(.Removed)), .delete)
        XCTAssertEqual(panel(group(banned: silent)), .refused(.nothingAllowed))
        XCTAssertEqual(panel(group(.Member, .creator(rank: nil), banned: silent)), .field)

        XCTAssertEqual(panel(secret(.active)), .field)
        XCTAssertEqual(panel(secret(.active)) { $0.isBlocked = true }, .unblock)
        XCTAssertEqual(panel(secret(.terminated)), .delete)
        XCTAssertEqual(panel(secret(.handshake)), .refused(.secretChatWaiting))
    }

    func testPinnedMessagesAreUnpinnedForAllOnlyByWhoMayPin() {
        func pinned(_ peer: Peer?, _ count: Int = 5, dialog: Bool = true) -> PinnedMessagesPanel { PinnedMessagesPanel(peer: peer, count: count, allowedInDialog: dialog) }
        XCTAssertEqual(pinned(channel(broadcast)), .hide)
        XCTAssertEqual(pinned(channel(broadcast, rights: .canDeleteMessages)), .hide)
        XCTAssertEqual(pinned(channel(broadcast, rights: .canEditMessages)), .unpinAll(5))
        XCTAssertEqual(pinned(channel(banned: .banPinMessages)), .hide)
        XCTAssertEqual(pinned(channel(personal: .banPinMessages)), .hide)
        XCTAssertEqual(pinned(channel()), .unpinAll(5))
        XCTAssertEqual(pinned(channel(rights: .canPinMessages, banned: .banPinMessages)), .unpinAll(5))
        XCTAssertEqual(pinned(group(banned: .banPinMessages)), .hide)
        XCTAssertEqual(pinned(group(.Member, .creator(rank: nil), banned: .banPinMessages)), .unpinAll(5))
        XCTAssertEqual(pinned(user(5)), .unpinAll(5)); XCTAssertEqual(pinned(user(5), dialog: false), .hide)
        XCTAssertEqual(pinned(secret(.active)), .hide)
        XCTAssertEqual(pinned(channel(), 0), .close); XCTAssertEqual(pinned(channel(broadcast), 0), .close)
    }

    func testWhatGoesAtOnceInSlowMode() {
        func batch(_ text: String, _ groups: [Int64?] = []) -> ChatSendingBatch { ChatSendingBatch(text: text, forwardGroups: groups) }
        XCTAssertNil(batch("Text").slowModeRefusal)
        XCTAssertNil(batch("", [nil]).slowModeRefusal)
        XCTAssertNil(batch("", [7, 7, 7]).slowModeRefusal)
        XCTAssertNil(batch(" \n ", [nil]).slowModeRefusal)
        XCTAssertEqual(batch("", [nil, nil]).slowModeRefusal, .several)
        XCTAssertEqual(batch("", [7, 7, 8]).slowModeRefusal, .several)
        XCTAssertEqual(batch("Text", [nil, nil]).slowModeRefusal, .several)
        XCTAssertEqual(batch("Text", [7, 7]).slowModeRefusal, .forwardWithComment)
        XCTAssertNil(batch(String(repeating: "a", count: 4096)).slowModeRefusal)
        XCTAssertEqual(batch(String(repeating: "a", count: 4097), [nil, nil]).slowModeRefusal, .tooLong)
        XCTAssertTrue(batch(" a").hasText)
        XCTAssertFalse(batch("").hasText); XCTAssertFalse(batch(" \n\t").hasText)
    }
}

import ChatCore
import ChatModeTypes
import Foundation
import InputView
import TelegramCore
import TelegramUtils
import XCTest

final class ChatBottomPanelStateTests: XCTestCase {
    private let groupId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3))
    private let silent: TelegramChatBannedRightsFlags = [.banSendText, .banSendInstantVideos, .banSendVoice, .banSendPhotos, .banSendVideos, .banSendStickers,
                                                             .banSendGifs, .banSendPolls, .banSendFiles, .banSendInline, .banSendMusic]

    private func channel(_ info: TelegramChannelInfo = .group(.init(flags: [])), flags: TelegramChannelFlags = [], status: TelegramChannelParticipationStatus = .member,
                         rights: TelegramChatAdminRightsFlags? = nil, banned: TelegramChatBannedRightsFlags = [], personal: TelegramChatBannedRightsFlags = [], direct: EnginePeer.Id? = nil) -> TelegramChannel {
        TelegramChannel(id: groupId, accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: status, info: info, flags: flags,
                        restrictionInfo: nil, adminRights: rights.map { TelegramChatAdminRights(rights: $0) }, bannedRights: TelegramChatBannedRights(flags: personal, untilDate: Int32.max),
                        defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: Int32.max), usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                        sendPaidMessageStars: nil, linkedMonoforumId: direct)
    }

    private func user(_ id: Int64, flags: UserInfoFlags = [], bot: Bool = false) -> TelegramUser {
        TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: nil,
                     photo: [], botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                     profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func state(_ peer: EngineRawPeer, mode: ChatMode = .history, inTopic: Bool = false, _ change: (inout ChatPresentationInterfaceState.Header) -> Void = { _ in }) -> ChatPresentationInterfaceState {
        let topic = ChatReplyThreadMessage(peerId: peer.id, threadId: 7, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil,
                                           maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false)
        return ChatPresentationInterfaceState(chatLocation: inTopic ? .thread(topic) : .peer(peer.id), chatMode: mode).updatingHeader {
            $0.peer = peer
            $0.notificationSettings = .defaultSettings
            change(&$0)
        }
    }

    private func origin(_ mode: (EngineMessage.Id) -> ReplyThreadMode) -> ChatMode {
        .thread(mode: mode(EngineMessage.Id(peerId: groupId, namespace: Namespaces.Message.Cloud, id: 1)))
    }

    private func title(_ state: ChatPresentationInterfaceState) -> String {
        switch state.state {
        case .normal: return "field"
        case let .action(title, _, _, _, _): return title
        case let .restricted(text), let .block(text): return text
        case let .newsChannel(data, _, _): return data.isMember ? "channel member" : "channel guest"
        default: return "other"
        }
    }

    private func topic(isMine: Bool = false) -> MessageHistoryThreadData {
        MessageHistoryThreadData(creationDate: 0, isOwnedByMe: isMine, author: groupId, info: .init(title: "Topic", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false,
                                 maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: true, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
    }

    private func sending(_ text: String, _ groups: [Int64?] = [], slow: Bool = true) -> ChatPresentationInterfaceState {
        let messages = groups.enumerated().map { index, group in
            EngineRawMessage(stableId: UInt32(index), stableVersion: 0, id: EngineMessage.Id(peerId: groupId, namespace: Namespaces.Message.Cloud, id: Int32(index + 1)), globallyUniqueId: nil, groupingKey: group,
                    groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [],
                    peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        return state(channel()) { $0.slowMode = slow ? SlowMode() : nil }.updatedInterfaceState {
            $0.withUpdatedInputState(ChatTextInputState(inputText: text)).withUpdatedForwardMessageIds(messages.map(\.id)).withUpdatedForwardMessages(messages)
        }
    }

    func testForwardRestrictionNamesOnlyProtectedChats() {
        let bot = user(5, bot: true)
        XCTAssertEqual([state(channel()), state(bot)].map(\.selectionPeerKind), ["secret", "secret"])
        XCTAssertEqual(state(bot) { $0.cachedData = CachedUserData().withUpdatedFlags(.copyProtectionEnabled) }.selectionPeerKind, "bot")
        XCTAssertEqual(state(channel(flags: .copyProtectionEnabled)).selectionPeerKind, "group")
        XCTAssertEqual(state(channel(.broadcast(.init(flags: [])), flags: .copyProtectionEnabled)).selectionPeerKind, "channel")
    }

    func testAnAdminWithoutTheRightReadsThatTheTopicIsClosed() {
        for mode in [.history, origin { .topic(origin: $0) }] {
            func inTopic(_ flags: TelegramChannelFlags = .isForum, _ rights: TelegramChatAdminRightsFlags? = nil, isMine: Bool = false, status: TelegramChannelParticipationStatus = .member) -> String {
                let topic = state(channel(flags: flags, status: status, rights: rights), mode: mode, inTopic: true) { $0.threadInfo = topic(isMine: isMine) }
                if case let .restricted(text) = topic.state { XCTAssertEqual(topic.sendRefusal(), text) } else { XCTAssertEqual(topic.sendRefusal() == nil, topic.state == .normal) }
                return title(topic)
            }
            XCTAssertEqual(inTopic(.isForum, .canDeleteMessages), "Chat.Input.TopicClosed")
            XCTAssertEqual(inTopic(), "Chat.Input.TopicClosed")
            XCTAssertEqual(inTopic(.isForum, .canManageTopics), "field")
            XCTAssertEqual(inTopic([.isForum, .isCreator]), "field")
            XCTAssertEqual(inTopic(.isForum, .canDeleteMessages, isMine: true), "field")
            XCTAssertEqual(inTopic(status: .left), "Chat.Input.Join")
            XCTAssertEqual(inTopic(status: .kicked), "Chat.Input.Delete")
        }
    }

    func testWhoWasRemovedFromABroadcastGroupCanDeleteIt() {
        XCTAssertEqual(title(state(channel(flags: .isGigagroup, status: .kicked))), "Chat.Input.Delete")
        XCTAssertEqual(title(state(channel(flags: .isGigagroup))), "Chat.Input.Mute")
        XCTAssertEqual(title(state(channel(flags: .isGigagroup, status: .left))), "Chat.Input.Join")
        XCTAssertEqual(title(state(channel(flags: .isGigagroup, rights: .canDeleteMessages))), "field")
    }

    func testNobodyWritesToVerificationCodesAndReplies() {
        let muted = TelegramPeerNotificationSettings.defaultSettings.withUpdatedMuteState(.muted(until: Int32.max))
        for id: Int64 in [489000, 1271266957] {
            XCTAssertEqual(title(state(user(id))), "Chat.Input.Mute")
            XCTAssertEqual(title(state(user(id)) { $0.notificationSettings = muted }), "Chat.Input.Unmute")
        }
        XCTAssertEqual(title(state(user(5))), "field")
    }

    func testPinnedMessagesNameWhatTheButtonDoes() {
        func pinned(_ peer: EngineRawPeer, _ count: Int = 5, dialog: Bool = true) -> String {
            let pin = ChatPinnedMessage(messageId: EngineMessage.Id(peerId: groupId, namespace: Namespaces.Message.Cloud, id: 1), message: nil, isLatest: true, totalCount: count)
            return title(state(peer, mode: .pinned) { ($0.pinnedMessageId, $0.canPinMessage) = (count > 0 ? pin : nil, dialog) })
        }
        let broadcast = TelegramChannelInfo.broadcast(.init(flags: []))
        XCTAssertEqual(pinned(channel(broadcast)), "Chat.Pinned.DontShow")
        XCTAssertEqual(pinned(channel(broadcast, rights: .canEditMessages)), "Chat.Pinned.UnpinAll_other")
        XCTAssertEqual(pinned(channel(banned: .banPinMessages)), "Chat.Pinned.DontShow")
        XCTAssertEqual(pinned(channel(rights: .canPinMessages, banned: .banPinMessages)), "Chat.Pinned.UnpinAll_other")
        XCTAssertEqual(pinned(channel()), "Chat.Pinned.UnpinAll_other")
        XCTAssertEqual(pinned(user(5)), "Chat.Pinned.UnpinAll_other")
        XCTAssertEqual(pinned(user(5), dialog: false), "Chat.Pinned.DontShow")
        XCTAssertEqual(pinned(channel(), 0), "Navigation.Close")
    }

    func testAGroupWithApprovalIsAskedToJoin() {
        XCTAssertEqual(title(state(channel(flags: .requestToJoin, status: .left))), "RequestJoin.Button")
        XCTAssertEqual(title(state(channel(flags: [.requestToJoin, .joinToSend], status: .left), mode: origin { .comments(origin: $0) })), "RequestJoin.Button")
        XCTAssertEqual(title(state(channel(status: .left))), "Chat.Input.Join")
        XCTAssertEqual(title(state(channel(flags: .requestToJoin))), "field")
    }

    func testCommentsOfAGroupWhereNothingMayBeSent() {
        func comments(_ status: TelegramChannelParticipationStatus, banned: TelegramChatBannedRightsFlags, rights: TelegramChatAdminRightsFlags? = nil, boosts: Int32? = nil) -> String {
            title(state(channel(status: status, rights: rights, banned: banned), mode: origin { .comments(origin: $0) }) { $0.cachedData = CachedChannelData().withUpdatedBoostsToUnrestrict(boosts) })
        }
        for status in [TelegramChannelParticipationStatus.left, .member] {
            XCTAssertEqual(comments(status, banned: silent), "Channel.Persmission.Denied.SendMessages.DefaultRestrictedText")
            XCTAssertEqual(comments(status, banned: silent, boosts: 2), "BoostGroup.ChatInput.Action")
            XCTAssertEqual(comments(status, banned: []), "field")
        }
        XCTAssertEqual(comments(.member, banned: silent, rights: .canDeleteMessages), "field")
        XCTAssertEqual(comments(.kicked, banned: []), "Chat.Comments.Kicked")
    }

    func testDirectMessagesAskOnlyAnAdminWhoAnswersThemToChooseAMessage() {
        XCTAssertEqual(title(state(channel(flags: .isMonoforum, rights: .canDeleteMessages))), "field")
        XCTAssertEqual(title(state(channel(flags: .isMonoforum, rights: .canManageDirect))), "Chat.Input.ReplyToAnswer.Monoforum_New")
        XCTAssertEqual(title(state(channel(flags: .isMonoforum))), "field")
        XCTAssertTrue(state(channel(flags: .isMonoforum, rights: .canDeleteMessages)).allowPostSuggestion)
    }

    func testAChannelIsNotWrittenByItsSubscribersBeforeItsSettingsAreKnown() {
        let broadcast = TelegramChannelInfo.broadcast(.init(flags: []))
        for settings in [nil, TelegramPeerNotificationSettings.defaultSettings] {
            XCTAssertEqual(title(state(channel(broadcast)) { $0.notificationSettings = settings }), "channel member")
            XCTAssertEqual(title(state(channel(broadcast, status: .left)) { $0.notificationSettings = settings }), "channel guest")
            XCTAssertEqual(title(state(channel(broadcast, rights: .canPostMessages)) { $0.notificationSettings = settings }), "field")
        }
    }

    func testBoostsAreAskedForOnlyWhileSomeAreMissing() {
        func boosted(_ required: Int32, _ applied: Int32?, rights: TelegramChatAdminRightsFlags? = nil, timeout: Int32? = 5) -> ChatPresentationInterfaceState {
            state(channel(rights: rights, banned: .banSendReactions)) {
                ($0.cachedData, $0.slowMode) = (CachedChannelData().withUpdatedBoostsToUnrestrict(required).withUpdatedAppliedBoosts(applied), SlowMode(timeout: timeout))
            }
        }
        XCTAssertNil(boosted(0, nil).totalBoostNeed); XCTAssertNil(boosted(3, 3).totalBoostNeed); XCTAssertNil(boosted(3, nil, rights: .canDeleteMessages).totalBoostNeed)
        XCTAssertEqual(boosted(3, 1).totalBoostNeed, 3)
        XCTAssertEqual(boosted(3, 1).boostNeed, 2); XCTAssertEqual(boosted(3, 1, timeout: nil).boostNeed, 0)
        let group = channel(banned: .banSendReactions)
        XCTAssertTrue(boosted(3, 3).canSendReactions(to: group)); XCTAssertFalse(boosted(3, 1).canSendReactions(to: group))
        XCTAssertFalse(state(user(5)) { $0.cachedData = boosted(3, 3).cachedData }.canSendReactions(to: group))
    }

    func testSlowModeNamesTheRightReason() {
        XCTAssertEqual(sending("", [nil, nil]).slowModeErrorText, "SlowMode.Multiple.Error")
        XCTAssertEqual(sending("Text", [nil]).slowModeErrorText, "SlowMode.ForwardComment.Error")
        XCTAssertEqual(sending(String(repeating: "a", count: 4097)).slowModeErrorText, "SlowMode.TooLong.Error")
        XCTAssertNil(sending("", [7, 7]).slowModeErrorText)
        XCTAssertNil(sending("", [nil, nil], slow: false).slowModeErrorText)
        XCTAssertFalse(sending("", [nil, nil]).abilityToSend); XCTAssertTrue(sending("", [nil, nil], slow: false).abilityToSend)
        let waiting = sending("Text").updatingHeader { $0.slowMode = SlowMode(timeout: 5) }
        XCTAssertEqual(waiting.slowModeErrorText, SlowMode(timeout: 5).errorText); XCTAssertNotNil(waiting.slowModeErrorText)
        XCTAssertFalse(waiting.abilityToSend)
    }

    func testTheOtherAnswersKeepTheirText() {
        let premium = CachedUserData().withUpdatedFlags(.premiumRequired), muted = TelegramPeerNotificationSettings.defaultSettings.withUpdatedMuteState(.muted(until: Int32.max))
        func person(_ flags: UserInfoFlags = .requirePremium, _ data: CachedUserData? = premium, me: UserInfoFlags = []) -> String { title(state(user(5, flags: flags)) { ($0.cachedData, $0.accountPeer) = (data, user(6, flags: me)) }) }
        XCTAssertEqual(person(), "Chat.Input.PremiumRequiredState")
        for allowed in [person([]), person(.requirePremium, nil), person(me: .isPremium)] { XCTAssertEqual(allowed, "field") }
        XCTAssertEqual(title(state(user(5)) { $0.isBlocked = true }), "Chat.Input.Unblock")
        XCTAssertEqual(title(state(channel(flags: .isForum)) { $0.isGeneralTopicClosed = true }), "Chat.Input.ReplyToAnswer")
        XCTAssertEqual(title(state(channel(personal: silent))), "Channel.Persmission.Denied.SendMessages.Forever")

        let left = TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(4)), title: "Group", photo: [], participantCount: 1, role: .member, membership: .Left, flags: [],
                                 defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        XCTAssertEqual(title(state(left)), "Chat.Input.Return")
        let secret = TelegramSecretChat(id: EnginePeer.Id(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(5)), creationDate: 0, regularPeerId: user(5).id, accessHash: 0, role: .creator, embeddedState: .handshake,
                                        messageAutoremoveTimeout: nil)
        XCTAssertEqual(title(state(secret) { $0.mainPeer = user(5) }), "Chat.Input.SecretChat.WaitingToUserOnline")

        let message = sending("", [nil]).interfaceState.forwardMessages[0]
        XCTAssertTrue(state(channel()).canAttach(.photos)); XCTAssertTrue(state(channel()).withEditMessage(message).canAttach(.photos))
        XCTAssertFalse(state(channel(flags: .isGigagroup)).canAttach(.photos))

        for status in [TelegramChannelParticipationStatus.member, .left] {
            let news = channel(.broadcast(.init(flags: .hasMonoforum)), flags: .isInNews, status: status, direct: groupId), isMember = status == .member
            guard case let .newsChannel(data, right, left) = state(news, { $0.notificationSettings = muted }).state else { return XCTFail() }
            XCTAssertEqual(data, .init(peerId: groupId, title: "Group", isMember: isMember, isMuted: isMember, isInNews: true))
            XCTAssertEqual(left != nil, isMember); XCTAssertNil(right)
        }
    }

    func testAPictureIsRefusedOnlyWhenNoWayToSendItIsFree() {
        func refusal(_ banned: TelegramChatBannedRightsFlags, applied: Int32 = 0) -> String? {
            state(channel(banned: banned)) { $0.cachedData = CachedChannelData().withUpdatedBoostsToUnrestrict(2).withUpdatedAppliedBoosts(applied) }.restrictionText(ifAllBanned: [.banSendPhotos, .banSendFiles])
        }
        for banned in [[], .banSendPhotos, .banSendFiles, .banSendText] as [TelegramChatBannedRightsFlags] { XCTAssertNil(refusal(banned)) }
        let pictures = channel(banned: [.banSendPhotos, .banSendFiles])
        XCTAssertNotNil(refusal([.banSendPhotos, .banSendFiles]))
        XCTAssertEqual(refusal([.banSendPhotos, .banSendFiles]), state(pictures).attachRestrictionText(.photos))
        XCTAssertNil(refusal([.banSendPhotos, .banSendFiles], applied: 2))
        XCTAssertNil(state(pictures).restrictionText(ifAllBanned: []))
    }

    func testSpacesAreNoMessage() {
        XCTAssertFalse(sending("  \n").abilityToSend)
        XCTAssertTrue(sending(" a").abilityToSend)
        XCTAssertTrue(sending(" ", [nil]).abilityToSend)
        XCTAssertNil(sending("  ", [nil]).slowModeErrorText)
        XCTAssertFalse(sending("  ", [nil]).slowModeMultipleLocked)
    }
}

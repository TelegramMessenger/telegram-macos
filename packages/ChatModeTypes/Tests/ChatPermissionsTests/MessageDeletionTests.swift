import Postbox
import RepliesPeerIds
import SharedCore
import TelegramCore
import XCTest
@testable import ChatPermissions

final class MessageDeletionTests: XCTestCase {
    private let hour: Int32 = 60 * 60, now: Int32 = 1_800_000_000
    private let supergroup = TelegramChannelInfo.group(.init(flags: []))
    private lazy var secretChat = TelegramSecretChat(id: PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(5)), creationDate: 0, regularPeerId: friend.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)

    func testAnOwnGroupMessageIsDeletedForEveryoneAsLongAsTheServerAllowsDeleting() {
        let chat = group(.member)
        XCTAssertEqual(reach(testMessage(in: chat, timestamp: ago(1))), .offersEveryone)
        XCTAssertEqual(reach(testMessage(in: chat, timestamp: ago(72))), .offersEveryone)
        XCTAssertEqual(reach(testMessage(in: chat, timestamp: ago(72), media: [note(.groupCreated(title: "Club"))])), .offersEveryone)
        XCTAssertEqual(reach(testMessage(in: chat, timestamp: ago(72)), revoke: 48 * hour), .onlyMe)
        XCTAssertEqual(reach(testMessage(in: chat, own: false, timestamp: ago(1))), .onlyMe)
        for role in [TelegramGroupRole.creator(rank: nil), .admin(.init(rights: [.canDeleteMessages]), rank: nil)] {
            XCTAssertEqual(reach(testMessage(in: group(role), own: false, timestamp: ago(72)), revoke: 48 * hour), .offersEveryone)
        }
    }

    func testAPrivateChatDeletesForBothExceptBotsRepliesAndFreshDice() {
        XCTAssertEqual(reach(testMessage(in: friend, own: false, timestamp: ago(72))), .offersEveryone)
        XCTAssertEqual(reach(testMessage(in: bot, timestamp: ago(1))), .onlyMe)
        XCTAssertEqual(reach(testMessage(in: testUser(RepliesPeerIds.current.id._internalGetInt64Value()), own: false, timestamp: ago(1))), .onlyMe)
        let dice = TelegramMediaDice(emoji: "\u{1F3B2}", tonAmount: nil, value: 4)
        XCTAssertEqual(reach(testMessage(in: friend, timestamp: ago(23), media: [dice])), .onlyMe)
        XCTAssertEqual(reach(testMessage(in: friend, timestamp: ago(24), media: [dice])), .offersEveryone)
        XCTAssertEqual(reach(testMessage(in: friend, own: false, timestamp: ago(1)), incoming: false), .onlyMe)
        XCTAssertEqual(reach(testMessage(in: friend, timestamp: ago(72)), incoming: false), .offersEveryone)
        XCTAssertEqual(reach(testMessage(in: friend, timestamp: ago(72)), privately: 48 * hour, incoming: false), .onlyMe)
    }

    func testChannelsSupergroupsAndSecretChatsDeleteForEveryoneWithoutAsking() {
        for chat in [testChannel(.canPostMessages), testChannel(nil, info: supergroup), secretChat] as [Peer] {
            XCTAssertEqual(reach(testMessage(in: chat, timestamp: ago(72))), .everyone)
        }
        XCTAssertEqual(reach(testMessage(in: me, timestamp: ago(1))), .onlyMe)
    }

    func testAMessageThatOnlyYouSeeIsDeletedForYou() {
        let chats: [Peer] = [testChannel(nil), testChannel(nil, info: supergroup), group(.member), group(.creator(rank: nil)), friend]
        for chat in chats {
            for own in [true, false] {
                let message = testMessage(in: chat, own: own, namespace: Namespaces.Message.EphemeralLocal, timestamp: ago(1))
                XCTAssertTrue(canDelete(message))
                XCTAssertEqual(reach(message), .onlyMe)
            }
        }
    }

    func testAScheduledMessageIsDeletedForYouBecauseNobodySawIt() {
        for chat in [testChannel(.canPostMessages), testChannel(nil, info: supergroup), group(.creator(rank: nil)), friend] as [Peer] {
            for namespace in Namespaces.Message.allScheduled {
                let message = testMessage(in: chat, namespace: namespace, timestamp: ago(-1))
                XCTAssertTrue(canDelete(message))
                XCTAssertEqual(reach(message), .onlyMe)
            }
        }
    }

    func testMessagesFromBeforeTheSupergroupFollowTheRulesOfTheirOldGroup() {
        for own in [true, false] {
            XCTAssertTrue(canDelete(testMessage(in: group(.member), own: own)))
        }
        XCTAssertEqual(reach(testMessage(in: group(.member), own: false, timestamp: ago(72))), .onlyMe)
        let owned = deletion([testMessage(in: group(.creator(rank: nil)), own: false, timestamp: ago(72))])
        XCTAssertEqual(owned.reach, .offersEveryone)
        XCTAssertEqual(owned.members, [])
    }

    func testTheNoteAboutAScreenshotStays() {
        for chat in [friend, secretChat] as [Peer] {
            for own in [true, false] {
                XCTAssertFalse(canDelete(testMessage(in: chat, own: own, media: [note(.historyScreenshot)])))
                XCTAssertTrue(canDelete(testMessage(in: chat, own: own, media: [note(.historyCleared)])))
            }
        }
    }

    func testWhoDeletesInAChannelAndASupergroup() {
        XCTAssertFalse(canDelete(testMessage(in: testChannel(nil), own: false)))
        XCTAssertFalse(canDelete(testMessage(in: testChannel(.canInviteUsers))))
        XCTAssertTrue(canDelete(testMessage(in: testChannel(.canPostMessages))))
        XCTAssertFalse(canDelete(testMessage(in: testChannel(.canPostMessages), media: [note(.pinnedMessageUpdated)])))
        XCTAssertTrue(canDelete(testMessage(in: testChannel(.canDeleteMessages), own: false)))
        XCTAssertTrue(canDelete(testMessage(in: testChannel(nil, info: supergroup))))
        XCTAssertFalse(canDelete(testMessage(in: testChannel(nil, info: supergroup), own: false)))
        XCTAssertFalse(canDelete(testMessage(in: testChannel(.canBanUsers, info: supergroup), own: false)))
        XCTAssertTrue(canDelete(testMessage(in: testChannel(.canDeleteMessages, info: supergroup), own: false)))
    }

    func testASuggestedPostWarnsUntilItIsADayOldAlsoAmongOthers() {
        let chat = testChannel(.canPostMessages), other = testMessage(in: chat, timestamp: ago(1))
        for currency in [CurrencyAmount.Currency.stars, .ton] {
            let post = { (hours: Int32) in testMessage(in: chat, timestamp: self.ago(hours), attributes: [PublishedSuggestedPostMessageAttribute(currency: currency)]) }
            for hours in [-48, 0, 1, 23] as [Int32] {
                XCTAssertEqual(deletion([post(hours)]).warning, .suggestedPost(currency))
                XCTAssertEqual(deletion([other, post(hours)]).warning, .suggestedPost(currency))
            }
            XCTAssertNil(deletion([post(24)]).warning)
            XCTAssertNil(deletion([post(48)]).warning)
        }
        XCTAssertNil(deletion([other]).warning)
    }

    func testAGiveawayWarnsUntilItHasEndedAlsoAmongOthers() {
        let chat = testChannel(.canPostMessages), other = testMessage(in: chat, timestamp: ago(1))
        let post = { (until: Int32) in
            testMessage(in: chat, timestamp: self.ago(1), media: [TelegramMediaGiveaway(flags: [], channelPeerIds: [chat.id], countries: [], quantity: 1, prize: .premium(months: 3), untilDate: until, prizeDescription: nil)])
        }
        XCTAssertEqual(deletion([post(now + 1)]).warning, .giveaway(until: now + 1))
        XCTAssertEqual(deletion([other, post(now + 1)]).warning, .giveaway(until: now + 1))
        XCTAssertNil(deletion([post(now)]).warning)
    }

    func testSeveralMessagesGoAsFarAsEachOfThemCan() {
        let old = group(.member), current = testChannel(nil, info: supergroup)
        let offered = testMessage(in: old, timestamp: ago(1)), mine = testMessage(in: old, own: false, timestamp: ago(1)), post = testMessage(in: current, timestamp: ago(1))
        XCTAssertEqual(deletion([offered, offered]).reach, .offersEveryone)
        XCTAssertEqual(deletion([offered, mine]).reach, .onlyMe)
        XCTAssertEqual(deletion([offered, post]).reach, .everyone)
        XCTAssertEqual(deletion([mine, post]).reach, .onlyMe)
        let onlyForMe = testMessage(in: current, own: false, namespace: Namespaces.Message.EphemeralLocal)
        XCTAssertEqual(deletion([onlyForMe, post]).reach, .everyone)
        XCTAssertEqual(deletion([onlyForMe, offered]).reach, .offersEveryone)
        XCTAssertEqual(deletion([onlyForMe, mine]).reach, .onlyMe)
        XCTAssertEqual([true, false].map { deletion([offered]).type(everyone: $0) }, [.forEveryone, .forLocalPeer])
        XCTAssertEqual([true, false].map { deletion([mine]).type(everyone: $0) }, [.forLocalPeer, .forLocalPeer])
        XCTAssertEqual([true, false].map { deletion([offered, post]).type(everyone: $0) }, [.forEveryone, .forEveryone])
    }

    func testAnAdminDecidesAboutEveryMemberWhoseMessagesAreDeleted() {
        let chat = testChannel([.canDeleteMessages, .canBanUsers], info: supergroup), other = testUser(7)
        let first = testMessage(in: chat, own: false), second = testMessage(in: chat, own: false, author: other)
        XCTAssertEqual(deletion([first, second, first]).members, [friend.id, other.id])
        XCTAssertTrue(deletion([first, second]).bansMembers)
        for own in [testMessage(in: chat), testMessage(in: chat, author: other)] {
            XCTAssertEqual(deletion([first, own]).members, [])
        }
        let onlyForMe = testMessage(in: chat, own: false, author: other, namespace: Namespaces.Message.EphemeralLocal)
        XCTAssertEqual(deletion([first, onlyForMe]).members, [friend.id])
        XCTAssertEqual(deletion([onlyForMe]).members, [])
        XCTAssertEqual(deletion([testMessage(in: chat, own: false, author: chat)]).members, [])
        for message in [testMessage(in: chat, own: false, author: me), testMessage(in: testChannel(.canDeleteMessages), own: false), testMessage(in: testChannel(.canBanUsers, info: supergroup), own: false)] {
            XCTAssertEqual(deletion([message]).members, [])
        }
        let withoutBans = deletion([testMessage(in: testChannel(.canDeleteMessages, info: supergroup), own: false)])
        XCTAssertEqual(withoutBans.members, [friend.id])
        XCTAssertFalse(withoutBans.bansMembers)
    }

    private var bot: TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(6)), accessHash: nil, firstName: "Bot", lastName: nil, username: nil, phone: nil, photo: [], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func ago(_ hours: Int32) -> Int32 { now - hours * hour }

    private func note(_ action: TelegramMediaActionType) -> TelegramMediaAction { TelegramMediaAction(action: action) }

    private func group(_ role: TelegramGroupRole) -> TelegramGroup {
        TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(4)), title: "Group", photo: [], participantCount: 3, role: role, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    }

    private func deletion(_ messages: [Message], revoke: Int32 = LimitsConfiguration.timeIntervalForever, privately: Int32 = LimitsConfiguration.timeIntervalForever, incoming: Bool = true) -> MessageDeletion {
        var limits = LimitsConfiguration.defaultValue
        limits.canRemoveIncomingMessagesInPrivateChats = incoming
        limits.maxMessageRevokeInterval = revoke
        limits.maxMessageRevokeIntervalInPrivateChats = privately
        return MessageDeletion(messages, account: .init(peerId: me.id, limits: limits, timestamp: now))
    }

    private func reach(_ message: Message, revoke: Int32 = LimitsConfiguration.timeIntervalForever, privately: Int32 = LimitsConfiguration.timeIntervalForever, incoming: Bool = true) -> MessageDeletion.Reach {
        deletion([message], revoke: revoke, privately: privately, incoming: incoming).reach
    }

    private func canDelete(_ message: Message) -> Bool { ChatPermissions.canDelete(message, accountPeerId: me.id) }
}

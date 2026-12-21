import Postbox
import TelegramCore
import XCTest
@testable import TelegramContext

final class MemberUpdateReplayTests: XCTestCase {
    private func member(_ number: Int64, title: String? = nil, admin: Bool = false, banned: Bool? = nil, creator: Bool = false) -> RenderedChannelParticipant {
        let id = PeerId(number)
        let user = TelegramUser(id: id, accessHash: nil, firstName: "Test", lastName: nil, username: nil,
                                phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                                usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                                profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let info = admin ? ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: [.canDeleteMessages]), promotedBy: PeerId(1), canBeEditedByAccountPeer: true) : nil
        let ban = banned.map { value in
            ChannelParticipantBannedInfo(rights: TelegramChatBannedRights(flags: value ? [.banReadMessages] : [.banChangeInfo], untilDate: 100), restrictedBy: PeerId(1), timestamp: 1, isMember: true)
        }
        let participant: ChannelParticipant = creator ? .creator(id: id, adminInfo: nil, rank: title) : .member(id: id, invitedAt: 0, adminInfo: info, banInfo: ban, rank: title, subscriptionUntilDate: nil)
        return RenderedChannelParticipant(participant: participant, peer: .user(user))
    }

    func testBatchReplaysInOrderAndOnlyReplacesFirstOccurrence() {
        let group = ChannelMemberListCategory.recent
        let a = member(1)
        let b = member(2)
        let c = member(3)
        let renamed = member(2, title: "Editor")
        let original = [a, b, b]
        XCTAssertEqual(group.replaying([(nil, renamed, nil)], on: original), [a, renamed, b])
        XCTAssertEqual(group.replaying([(nil, c, true), (nil, renamed, nil), (b.participant, nil, nil), (nil, a, false)], on: original), [c, b])
        XCTAssertEqual(group.replaying([(nil, b, nil)], on: original), original)
        XCTAssertNil(group.replaying([(c.participant, nil, nil), (nil, nil, nil)], on: original))
        XCTAssertNil(group.replaying([], on: original))
        XCTAssertEqual(original, [a, b, b])
    }

    func testAdminReplayUsesTheCurrentRoleForRemovalAndKeepsCreators() {
        let group = ChannelMemberListCategory.admins(nil)
        let owner = member(1, creator: true)
        let admin = member(2, admin: true)
        let plain = member(2)
        let promoted = member(2, creator: true)
        XCTAssertEqual(group.replaying([(nil, admin, nil)], on: [owner]), [admin, owner])
        XCTAssertEqual(group.replaying([(nil, admin, nil), (plain.participant, nil, nil)], on: [owner]), [owner])
        XCTAssertEqual(group.replaying([(nil, plain, nil)], on: [owner, admin]), [owner])
        XCTAssertEqual(group.replaying([(nil, promoted, nil)], on: [owner, admin]), [owner, promoted])
        XCTAssertNil(group.replaying([(admin.participant, nil, nil)], on: [promoted]))
        XCTAssertEqual(ChannelMemberListCategory.admins("other").replaying([(admin.participant, promoted, nil)], on: [owner]), [promoted, owner])
    }

    func testRestrictionChangesMoveOnlyMatchingRoles() {
        let restricted = member(1, banned: false)
        let banned = member(1, banned: true)
        let plain = member(1)
        let limited = ChannelMemberListCategory.restricted(nil)
        let removed = ChannelMemberListCategory.banned(nil)
        XCTAssertEqual(limited.replaying([(nil, restricted, nil)], on: []), [restricted])
        XCTAssertEqual(limited.replaying([(nil, banned, nil)], on: [restricted]), [])
        XCTAssertEqual(removed.replaying([(nil, banned, nil)], on: []), [banned])
        XCTAssertEqual(removed.replaying([(nil, plain, nil)], on: [banned]), [])
        XCTAssertNil(removed.replaying([(banned.participant, nil, nil)], on: [restricted]))
        XCTAssertEqual(ChannelMemberListCategory.recent.replaying([(nil, restricted, false)], on: []), [restricted])
        XCTAssertEqual(ChannelMemberListCategory.recent.replaying([(nil, banned, true)], on: [restricted]), [])
    }

    func testExistingOnlyAndFilteredListsPreserveTheirUpdateRules() {
        let original = member(1)
        let updated = member(1, title: "New")
        for group in [ChannelMemberListCategory.contacts(nil), .bots(nil)] {
            XCTAssertNil(group.replaying([(nil, updated, true)], on: []))
            XCTAssertEqual(group.replaying([(nil, updated, nil)], on: [original]), [updated])
            XCTAssertEqual(group.replaying([(nil, updated, false)], on: [original]), [])
        }
        for group in [ChannelMemberListCategory.contacts("test"), .bots("test"), .mentions(nil, nil)] {
            XCTAssertNil(group.replaying([(nil, updated, true), (original.participant, nil, nil)], on: [original]))
        }
        XCTAssertEqual(ChannelMemberListCategory.recentSearch("test").replaying([(nil, updated, true)], on: []), [updated])
        XCTAssertEqual(ChannelMemberListCategory.recentSearch("other").replaying([(nil, updated, true)], on: [original]), [])
    }
}

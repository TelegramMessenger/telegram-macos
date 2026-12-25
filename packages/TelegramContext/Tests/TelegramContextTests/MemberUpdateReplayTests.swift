import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramContext

final class MemberUpdateReplayTests: XCTestCase {
    private final class MemberList: ChannelMemberCategoryListContext {
        let category: ChannelMemberListCategory
        var list: [RenderedChannelParticipant], replays = 0
        var listState: Signal<ChannelMemberListState, NoError> { .never() }

        init(_ category: ChannelMemberListCategory, _ list: [RenderedChannelParticipant]) {
            (self.category, self.list) = (category, list)
        }

        func loadMore() {}
        func reset(_ force: Bool) {}
        func forceUpdateHead() {}
        func replayUpdates(_ updates: [(ChannelParticipant?, RenderedChannelParticipant?, Bool?)]) {
            replays += 1
            list = category.replaying(updates, on: list) ?? list
        }
    }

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

    func testAddedMembersAreReplayedTogetherWithTheSameResult() {
        let chat = PeerId(1_000)
        let kinds: [(PeerChannelMemberContextKey, ChannelMemberListCategory)] = [
            (.recent, .recent), (.recentSearch("test"), .recentSearch("test")), (.admins(nil), .admins(nil)), (.contacts(nil), .contacts(nil)),
            (.restricted(nil), .restricted(nil)), (.banned(nil), .banned(nil)), (.mentions(threadId: nil, query: nil), .mentions(nil, nil)),
        ]
        func someone() -> RenderedChannelParticipant {
            member(.random(in: 1...12), title: ["a", "b", nil].randomElement()!, admin: .random(), banned: [true, false, nil].randomElement()!, creator: .random(in: 0..<8) == 0)
        }
        Queue.mainQueue().sync {
            for _ in 0..<300 {
                let original = (0..<8).map { _ in someone() }, cached = (0..<4).map { _ in someone() }
                let results = (0..<10).map { _ -> (ChannelParticipant?, RenderedChannelParticipant)? in
                    .random(in: 0..<5) == 0 ? nil : (Bool.random() ? someone().participant : nil, someone())
                }
                func replay(_ body: (PeerChannelMemberCategoriesContextsManagerImpl) -> Void) -> ([MemberList], [RenderedChannelParticipant?]) {
                    let impl = PeerChannelMemberCategoriesContextsManagerImpl()
                    for item in cached { impl[chat, item.peer.id] = item }
                    let lists = kinds.map { MemberList($0.1, original) }
                    let readers = zip(kinds, lists).map { kind, list in impl.getContext(peerId: chat, key: kind.0, requestUpdate: false, updated: { _ in }) { list }.0 }
                    body(impl)
                    readers.forEach { $0.dispose() }
                    return (lists, (1...12).map { impl[chat, PeerId($0)] })
                }
                let single = replay { impl in
                    for case let (previous, updated)? in results { impl.replayUpdates(peerId: chat, [(previous, updated, nil)]) }
                }
                let together = replay { $0.replayAdded(peerId: chat, results) }
                XCTAssertEqual(together.0.map(\.list), single.0.map(\.list))
                XCTAssertEqual(together.1, single.1)
                XCTAssertEqual(together.0.map(\.replays), kinds.map { _ in 1 })
            }
        }
    }
}

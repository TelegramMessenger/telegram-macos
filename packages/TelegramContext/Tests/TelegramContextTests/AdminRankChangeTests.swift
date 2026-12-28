import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramContext

final class AdminRankChangeTests: XCTestCase {
    private func rendered(_ participant: ChannelParticipant) -> RenderedChannelParticipant {
        let user = TelegramUser(id: participant.peerId, accessHash: nil, firstName: "Test", lastName: nil, username: nil,
                                phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                                usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                                profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        return RenderedChannelParticipant(participant: participant, peer: .user(user))
    }

    private func member(_ id: Int64, title: String? = nil, admin: Bool = false, invitedAt: Int32 = 0) -> RenderedChannelParticipant {
        let info = admin ? ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: [.canDeleteMessages]), promotedBy: EnginePeer.Id(1), canBeEditedByAccountPeer: true) : nil
        return rendered(.member(id: EnginePeer.Id(id), invitedAt: invitedAt, adminInfo: info, banInfo: nil, rank: title, subscriptionUntilDate: nil))
    }

    func testOnlyRankChangesRequireAWrite() {
        let owner = rendered(.creator(id: EnginePeer.Id(1), adminInfo: nil, rank: nil))
        let admin = member(2, title: "Editor", admin: true)
        let initial = [owner, admin, member(3)]
        let expected: [EnginePeer.Id: CachedChannelAdminRank] = [EnginePeer.Id(1): .owner(nil), EnginePeer.Id(2): .admin("Editor"), EnginePeer.Id(3): .member(nil)]
        XCTAssertEqual(CachedChannelAdminRank.changes(from: [], to: initial), expected)
        XCTAssertNil(CachedChannelAdminRank.changes(from: initial, to: initial))
        XCTAssertNil(CachedChannelAdminRank.changes(from: initial, to: [member(3), admin, owner]))
        XCTAssertNil(CachedChannelAdminRank.changes(from: initial, to: [owner, admin, member(3, invitedAt: 10)]))
        XCTAssertEqual(CachedChannelAdminRank.changes(from: initial, to: []), [:])
    }

    func testChangedRolesTitlesAndIdsProduceTheCompleteSnapshot() {
        let initial = [member(1), member(2, title: "Editor", admin: true)]
        XCTAssertEqual(CachedChannelAdminRank.changes(from: initial, to: [member(1), member(2, title: "Editor")]), [EnginePeer.Id(1): .member(nil), EnginePeer.Id(2): .member("Editor")])
        XCTAssertEqual(CachedChannelAdminRank.changes(from: initial, to: [member(1), member(2, title: "Mod", admin: true)]), [EnginePeer.Id(1): .member(nil), EnginePeer.Id(2): .admin("Mod")])
        XCTAssertEqual(CachedChannelAdminRank.changes(from: initial, to: [member(3), initial[1]]), [EnginePeer.Id(3): .member(nil), EnginePeer.Id(2): .admin("Editor")])
    }

    func testLastOccurrenceWinsAcrossOverlappingPages() {
        let first = member(1)
        let second = member(1, title: "Editor", admin: true)
        XCTAssertNil(CachedChannelAdminRank.changes(from: [first, second], to: [second]))
        XCTAssertEqual(CachedChannelAdminRank.changes(from: [first, second], to: [second, first]), [EnginePeer.Id(1): .member(nil)])
    }

    func testRankChangesMatchLastWriteSnapshotsAcrossOverlappingPages() {
        let highId = (Int64(1) << 35) | 1
        let variants: [(RenderedChannelParticipant, CachedChannelAdminRank)] = [
            (member(1), .member(nil)),
            (member(1, invitedAt: 20), .member(nil)),
            (member(1, title: "Editor", admin: true), .admin("Editor")),
            (rendered(.creator(id: EnginePeer.Id(1), adminInfo: nil, rank: "Editor")), .owner("Editor")),
            (member(2, title: "Helper"), .member("Helper")),
            (member(highId), .member(nil))
        ]
        var snapshots: [([RenderedChannelParticipant], [EnginePeer.Id: CachedChannelAdminRank])] = [([], [:])]
        for (first, firstRank) in variants {
            let ranks = [first.participant.peerId: firstRank]
            snapshots.append(([first], ranks))
            for (second, secondRank) in variants {
                var pair = ranks
                pair[second.participant.peerId] = secondRank
                snapshots.append(([first, second], pair))
                pair[first.participant.peerId] = firstRank
                snapshots.append(([first, second, first], pair))
            }
        }
        for (previous, oldRanks) in snapshots {
            for (updated, newRanks) in snapshots {
                XCTAssertEqual(CachedChannelAdminRank.changes(from: previous, to: updated), oldRanks == newRanks ? nil : newRanks)
            }
        }
    }

    func testParticipantCacheKeepsBothNamespacesAndHighIdBits() {
        let state = PeerChannelMemberCategoriesContextsManagerImpl()
        let ids = [EnginePeer.Id(5), EnginePeer.Id((1 << 32) | 5), EnginePeer.Id((2 << 32) | 5), EnginePeer.Id((1 << 35) | 5)]
        for (row, channel) in ids.enumerated() {
            for (column, user) in ids.enumerated() {
                state[channel, user] = member(user.toInt64(), invitedAt: Int32(row * ids.count + column))
            }
        }
        state.replayUpdates(peerId: ids[1], [(member(5).participant, nil, false)])
        for (row, channel) in ids.enumerated() {
            for (column, user) in ids.enumerated() {
                if row == 1 && column == 0 {
                    XCTAssertNil(state[channel, user])
                } else {
                    let expected = member(user.toInt64(), invitedAt: Int32(row * ids.count + column))
                    XCTAssertEqual(state[channel, user]?.participant, expected.participant)
                }
            }
        }
    }

    func testReplayedRolesRefreshOnlyTheCachedChannel() {
        let state = PeerChannelMemberCategoriesContextsManagerImpl()
        let first = EnginePeer.Id(100)
        let second = EnginePeer.Id(101)
        let original = member(1, title: "Helper")
        let promoted = member(1, title: "Editor", admin: true)
        let owner = rendered(.creator(id: EnginePeer.Id(1), adminInfo: nil, rank: "Owner"))
        state[first, EnginePeer.Id(1)] = original
        state[second, EnginePeer.Id(1)] = original
        state.replayUpdates(peerId: first, [(original.participant, promoted, nil), (nil, member(2), nil)])
        XCTAssertEqual(state[first, EnginePeer.Id(1)]?.participant, promoted.participant)
        XCTAssertEqual(state[second, EnginePeer.Id(1)]?.participant, original.participant)
        XCTAssertNil(state[first, EnginePeer.Id(2)])
        state.replayUpdates(peerId: first, [(promoted.participant, owner, nil)])
        XCTAssertEqual(state[first, EnginePeer.Id(1)]?.participant, owner.participant)
    }

    func testReplayDropsFormerMembersUntilFetchedAgain() {
        let state = PeerChannelMemberCategoriesContextsManagerImpl()
        let channel = EnginePeer.Id(100)
        let original = member(1, title: "Editor", admin: true)
        state[channel, EnginePeer.Id(1)] = original
        state.replayUpdates(peerId: channel, [(original.participant, nil, false)])
        XCTAssertNil(state[channel, EnginePeer.Id(1)])
        state[channel, EnginePeer.Id(1)] = original
        state.replayUpdates(peerId: channel, [(original.participant, member(1), false)])
        XCTAssertNil(state[channel, EnginePeer.Id(1)])
    }

    private final class List: ChannelMemberCategoryListContext {
        let listState = Signal<ChannelMemberListState, NoError>.never()
        var replay: (() -> Void)?

        func loadMore() {}
        func reset(_ force: Bool) {}
        func forceUpdateHead() {}
        func replayUpdates(_ updates: [(ChannelParticipant?, RenderedChannelParticipant?, Bool?)]) {
            replay?()
        }
    }

    func testCallbackCanReadTheNewRoleAndOnlyItsChannelReceivesTheUpdate() {
        let state = PeerChannelMemberCategoriesContextsManagerImpl()
        let channel = EnginePeer.Id(100)
        let previous = member(1)
        let promoted = member(1, title: "Editor", admin: true)
        Queue.mainQueue().sync {
            let list = List()
            let other = List()
            var callbacks = 0
            list.replay = { [weak state] in
                callbacks += 1
                XCTAssertEqual(state?[channel, EnginePeer.Id(1)]?.participant, promoted.participant)
            }
            other.replay = { XCTFail("Wrong channel") }
            let first = state.getContext(peerId: channel, key: .bots(nil), requestUpdate: false, updated: { _ in }) { list }
            let second = state.getContext(peerId: EnginePeer.Id(101), key: .bots(nil), requestUpdate: false, updated: { _ in }) { other }
            state[channel, EnginePeer.Id(1)] = previous
            state.replayUpdates(peerId: channel, [(previous.participant, promoted, nil)])
            XCTAssertEqual(callbacks, 1)
            state[channel, EnginePeer.Id(1)] = nil
            state.replayRank(peerId: channel, memberId: EnginePeer.Id(1), previous: previous.participant, updated: promoted)
            XCTAssertEqual(callbacks, 2)
            XCTAssertEqual(state[channel, EnginePeer.Id(1)]?.participant, promoted.participant)
            first.0.dispose()
            second.0.dispose()
        }
    }
}

import ChatPermissions
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import XCTest
@testable import PeerInfoUI

final class PeerMediaDeleteAdminsTests: XCTestCase {
    func testDeliversTheFirstLoadedListOnceAndDropsTheSubscription() {
        let subscription = MetaDisposable()
        var disposed = false
        subscription.set(ActionDisposable { disposed = true })
        var update: ((ChannelMemberListState) -> Void)?
        var delivered: [[PeerId]] = []
        let disposable = peerMediaDeleteAdmins { updated in
            update = updated
            return subscription
        }.start(next: { delivered.append($0.map(\.peer.id)) })
        defer { disposable.dispose() }

        update?(state([], .loading(initial: true)))
        XCTAssertEqual(delivered, [])
        XCTAssertFalse(disposed)
        update?(state([admin(1)], .ready(hasMore: false)))
        update?(state([admin(1), admin(2)], .ready(hasMore: false)))
        XCTAssertEqual(delivered, [[testUser(id: 1).id]])
        XCTAssertTrue(disposed)
    }

    func testAnAdminDecidesAboutEveryChosenMemberWhoIsNoAdmin() {
        let deletion = deletion([1, 2, 3, 2])
        XCTAssertEqual(PeerMediaModeration.members(deletion, admins: []), [1, 2, 3].map { testUser(id: $0).id })
        XCTAssertEqual(PeerMediaModeration.members(deletion, admins: [admin(1)]), [2, 3].map { testUser(id: $0).id })
        XCTAssertEqual(PeerMediaModeration.members(deletion, admins: [admin(1), admin(2), admin(3)]), [])
    }

    func testOnlyAnAdminWhoBansMembersIsOfferedBanning() {
        XCTAssertEqual(PeerMediaModeration.choices(deletion([1], rights: [.canDeleteMessages, .canBanUsers])), [.delete, .ban, .reportSpam, .deleteAll])
        XCTAssertEqual(PeerMediaModeration.choices(deletion([1])), [.delete, .reportSpam, .deleteAll])
    }

    private func deletion(_ authors: [Int64], rights: TelegramChatAdminRightsFlags = .canDeleteMessages) -> MessageDeletion {
        let chat = testChannel(id: 4, adminRights: .init(rights: rights))
        let messages = authors.map { author in
            Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: .Incoming, tags: [], globalTags: [], localTags: [],
                    customTags: [], forwardInfo: nil, author: testUser(id: author), text: "", attributes: [], media: [], peers: SimpleDictionary([chat.id: chat]), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        return MessageDeletion(messages, account: .init(peerId: testUser(id: 9).id, limits: .defaultValue, timestamp: 0))
    }

    private func state(_ list: [RenderedChannelParticipant], _ loadingState: ChannelMemberListLoadingState) -> ChannelMemberListState {
        ChannelMemberListState(list: list, peerStoryStats: [:], loadingState: loadingState)
    }

    private func admin(_ id: Int64) -> RenderedChannelParticipant {
        let user = testUser(id: id)
        return RenderedChannelParticipant(participant: .member(id: user.id, invitedAt: 0, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .user(user))
    }
}

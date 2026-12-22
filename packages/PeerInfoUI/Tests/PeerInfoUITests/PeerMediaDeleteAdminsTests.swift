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

    private func state(_ list: [RenderedChannelParticipant], _ loadingState: ChannelMemberListLoadingState) -> ChannelMemberListState {
        ChannelMemberListState(list: list, peerStoryStats: [:], loadingState: loadingState)
    }

    private func admin(_ id: Int64) -> RenderedChannelParticipant {
        let user = testUser(id: id)
        return RenderedChannelParticipant(participant: .member(id: user.id, invitedAt: 0, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .user(user))
    }
}

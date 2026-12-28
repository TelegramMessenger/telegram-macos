import SwiftSignalKit
import TelegramCore
import XCTest
@testable import ChatListUI

final class CommunityActivitiesTests: XCTestCase {
    func testOnlyTypingInTheCommunityUpdatesIt() {
        let chats = ValuePromise<Set<EnginePeer.Id>>([peer(1), peer(2)]), activities = ValuePromise(typing([]))
        var received: [PeerListState.InputActivities] = []
        let disposable = activitiesInChats(chats.get(), activities.get()).start(next: { received.append($0) })
        defer { disposable.dispose() }

        activities.set(typing([peer(9)]))
        activities.set(typing([]))
        XCTAssertEqual(received, [typing([])])

        activities.set(typing([peer(1), peer(9)]))
        activities.set(typing([peer(1)]))
        XCTAssertEqual(received, [typing([]), typing([peer(1)])])

        activities.set(typing([]))
        XCTAssertEqual(received, [typing([]), typing([peer(1)]), typing([])])
    }

    func testTypingInAChatAddedToTheCommunityAppears() {
        let chats = ValuePromise<Set<EnginePeer.Id>>([peer(1)]), activities = ValuePromise(typing([peer(2)]))
        var received: [PeerListState.InputActivities] = []
        let disposable = activitiesInChats(chats.get(), activities.get()).start(next: { received.append($0) })
        defer { disposable.dispose() }

        chats.set([peer(1), peer(2)])
        XCTAssertEqual(received, [typing([]), typing([peer(2)])])
    }

    func testVoiceChatAndTopicActivitiesAreNotShown() {
        let other: [PeerActivitySpace.Category] = [.voiceChat, .thread(7)]
        for category in other {
            let activities = PeerListState.InputActivities(activities: [PeerActivitySpace(peerId: peer(1), category: category): []])
            XCTAssertEqual(activities.inChats([peer(1)]), typing([]))
        }
    }

    private func peer(_ id: Int64) -> EnginePeer.Id { EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)) }

    private func typing(_ peers: [EnginePeer.Id]) -> PeerListState.InputActivities {
        .init(activities: Dictionary(uniqueKeysWithValues: peers.map { (PeerActivitySpace(peerId: $0, category: .global), []) }))
    }
}

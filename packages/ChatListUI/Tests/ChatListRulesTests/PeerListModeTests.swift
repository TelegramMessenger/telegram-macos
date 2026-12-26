import Postbox
import TelegramCore
import XCTest
@testable import ChatListRules

final class PeerListModeTests: XCTestCase {
    func testModeHeaderFamilies() {
        let id = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9))
        let cases: [(PeerListMode, Bool, Bool, Bool)] = [
            (.plain, true, false, false), (.folder(.archive), true, false, false),
            (.folder(.root), false, false, false), (.filter(5), false, false, false),
            (.forum(id, false, true), true, true, false), (.forum(id, true, false), true, true, true),
            (.savedMessagesChats(peerId: id), true, true, false), (.community(id), false, false, false)
        ]
        for (mode, plain, forumLike, full) in cases {
            XCTAssertEqual(mode.isPlain, plain)
            XCTAssertEqual(mode.isForumLike, forumLike)
            XCTAssertEqual(mode.isFullForum, full)
        }
    }

    func testAListThatLosesItsForumDrawsAgainAndOnlyTheForumPageLeaves() {
        let id = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9))
        let cases: [(PeerListMode, Bool, Bool, Bool, Bool)] = [
            (.plain, false, false, true, false), (.folder(.archive), false, false, true, false),
            (.plain, true, false, true, false), (.plain, true, true, true, false),
            (.forum(id, false, false), false, false, false, true), (.forum(id, false, false), true, false, true, false),
            (.forum(id, false, false), true, true, true, true)
        ]
        for (mode, hasForum, asTabs, draws, leaves) in cases {
            var left = false
            XCTAssertEqual(mode.drawsForumChange(hasForum: hasForum, asTabs: asTabs, leave: { left = true }), draws)
            XCTAssertEqual(left, leaves)
        }
    }
}

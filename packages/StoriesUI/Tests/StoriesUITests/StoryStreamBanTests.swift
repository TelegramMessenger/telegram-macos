import XCTest
import LoomCore
import TelegramCore
@testable import StoriesUI

final class StoryStreamBanTests: XCTestCase {
    func testBanOptionBlocksOnOwnStoryAndRemovesFromChannelOtherwise() {
        let account = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let channel = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2))
        let ban: [Value] = [.bool(true), .bool(false), .bool(false)]
        XCTAssertEqual(StoryStreamBan(ban, storyPeerId: account, accountPeerId: account), .block)
        XCTAssertEqual(StoryStreamBan(ban, storyPeerId: channel, accountPeerId: account), .channel(channel))
        XCTAssertNil(StoryStreamBan([.bool(false), .bool(true), .bool(true)], storyPeerId: channel, accountPeerId: account))
    }
}

import XCTest
import Postbox
import TelegramCore
@testable import ChatPermissions

final class OwnChannelPostTests: XCTestCase {
    private func canManage(_ rights: TelegramChatAdminRightsFlags?, own: Bool, media: [Media] = []) -> Bool {
        let channel = testChannel(rights)
        return canManageOwnChannelPost(testMessage(in: channel, own: own, media: media), channel: channel)
    }

    func testPostRightCoversOnlyOwnPosts() {
        XCTAssertTrue(canManage([.canPostMessages], own: true))
        XCTAssertFalse(canManage([.canPostMessages], own: false))
    }

    func testOwnPostNeedsPostRight() {
        XCTAssertFalse(canManage([.canInviteUsers], own: true))
        XCTAssertFalse(canManage(nil, own: true))
    }

    func testServiceMessageIsExcluded() {
        XCTAssertFalse(canManage([.canPostMessages], own: true, media: [TelegramMediaAction(action: .pinnedMessageUpdated)]))
    }
}

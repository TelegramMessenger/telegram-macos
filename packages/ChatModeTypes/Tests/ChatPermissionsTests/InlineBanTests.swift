import XCTest
import Postbox
import TelegramCore
@testable import ChatPermissions

final class InlineBanTests: XCTestCase {
    private func group(_ banned: TelegramChatBannedRightsFlags, admin: TelegramChatAdminRightsFlags? = nil) -> TelegramChannel {
        testChannel(admin, info: .group(.init(flags: [])), banned: banned)
    }

    func testAGroupCanBanTheResultsOfBots() {
        XCTAssertEqual(bannedPermission(from: group(.banSendInline), for: .banSendInline)?.personal, false)
        XCTAssertNil(bannedPermission(from: group(.banSendStickers), for: .banSendInline))
        XCTAssertNil(bannedPermission(from: group(.banSendInline, admin: .canDeleteMessages), for: .banSendInline), "admins are not limited")
        XCTAssertNil(bannedPermission(from: friend, for: .banSendInline))
    }
}

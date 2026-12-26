import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest
@testable import FeatureScreensUI

final class ChannelEventLogRightsTests: XCTestCase {
    func testBundledServiceRights() {
        XCTAssertFalse(stringForRight(right: .canInviteUsers, isGroup: true, defaultBannedRights: nil).isEmpty)
        XCTAssertEqual(stringForRight(right: [], isGroup: true, defaultBannedRights: nil), "")
    }

    func testAChannelAsksInChannelWordsAndAGroupInGroupWords() {
        for right: TelegramChatAdminRightsFlags in [.canChangeInfo, .canInviteUsers] {
            XCTAssertNotEqual(stringForRight(right: right, isGroup: true, defaultBannedRights: nil), stringForRight(right: right, isGroup: false, defaultBannedRights: nil), "\(right)")
        }
        for isGroup in [true, false] {
            XCTAssertFalse(stringForRight(right: .canManageWelcomeMessages, isGroup: isGroup, defaultBannedRights: nil).isEmpty)
            XCTAssertNotEqual(stringForRight(right: .canManageWelcomeMessages, isGroup: isGroup, defaultBannedRights: nil, isBot: true), stringForRight(right: .canManageWelcomeMessages, isGroup: isGroup, defaultBannedRights: nil))
        }
    }
}

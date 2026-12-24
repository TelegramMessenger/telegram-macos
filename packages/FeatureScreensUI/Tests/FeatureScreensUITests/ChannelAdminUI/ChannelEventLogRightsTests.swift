import Foundation
import LoomCore
import Postbox
import XCTest
@testable import FeatureScreensUI

final class ChannelEventLogRightsTests: XCTestCase {
    func testBundledServiceRights() {
        XCTAssertFalse(stringForRight(right: .canInviteUsers, isGroup: true, defaultBannedRights: nil).isEmpty)
        XCTAssertEqual(stringForRight(right: [], isGroup: true, defaultBannedRights: nil), "")
    }
}

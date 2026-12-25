import XCTest
import AppAnalytics
import ChatModeTypes
import InAppSettings
import FeatureNavigation
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import PremiumUI

final class PremiumAppActionsTests: XCTestCase {
    func testLimitPreservesUploadSize() {
        for size in [nil, 123] as [Int?] {
            guard case let .uploadFile(result) = PremiumLimitKind.uploadFile(size) else {
                return XCTFail("Expected upload limit")
            }
            XCTAssertEqual(result, size)
        }
        XCTAssertEqual(PremiumLimitKind.publicLink.eventSource, .double_limits(.channels_public))
    }
}

import AppAnalytics
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testLocationWithoutPaidMessageSettingsSendsOnce() throws {
        try cardContext { _, _, interaction in
            var sent = 0
            interaction.confirmLocationSend(analyticsContext: Analytics.shared.unresolvedContext()) { sent += 1 }
            XCTAssertEqual(sent, 1)
        }
    }
}

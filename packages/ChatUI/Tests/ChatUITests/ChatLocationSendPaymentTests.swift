import AppAnalytics
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testLocationWithoutPaidMessageSettingsSendsOnce() throws {
        try cardContext { context, _, interaction in
            var sent = 0
            confirmLocationSendPayment(interaction, presentation: interaction.presentation, context: context, analyticsContext: {
                XCTFail("An unpaid location send should not present a payment")
                return Analytics.shared.unresolvedContext()
            }, showPurchase: { _, _ in
                XCTFail("An unpaid location send should not offer a Stars purchase")
            }, invoke: {
                sent += 1
            })
            XCTAssertEqual(sent, 1)
        }
    }
}

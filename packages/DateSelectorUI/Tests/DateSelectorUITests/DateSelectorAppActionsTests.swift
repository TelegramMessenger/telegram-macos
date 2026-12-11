import InputDataUI
import Postbox
import XCTest
@testable import DateSelectorUI

final class DateSelectorAppActionsTests: XCTestCase {
    func testScheduleRequestKeepsPeer() {
        let peerId = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(0), id: PeerId.Id._internalFromInt64Value(21))
        guard case let .schedule(result) = DateSelectorMode(.schedule(peerId)) else {
            return XCTFail("Expected schedule mode")
        }
        XCTAssertEqual(result, peerId)
    }

    func testDateRequestKeepsTitles() {
        guard case let .date(title, doneTitle) = DateSelectorMode(.date(title: "Choose a date", doneTitle: "Save")) else {
            return XCTFail("Expected date mode")
        }
        XCTAssertEqual(title, "Choose a date")
        XCTAssertEqual(doneTitle, "Save")
    }
}

import XCTest
@testable import TelegramCallsCore

final class ScheduledCallUpdateTests: XCTestCase {
    func testScheduledCallKeepsUpdatingItsSummary() {
        XCTAssertEqual(scheduledCallUpdateAction(serverScheduleTimestamp: 1000, isScheduledStarted: false), .updateSummary)
    }

    func testCallStartedByAnotherAdminIsJoined() {
        XCTAssertEqual(scheduledCallUpdateAction(serverScheduleTimestamp: nil, isScheduledStarted: false), .join)
    }

    func testUpdatesWhileOurStartRequestIsInFlightAreLeftToThatRequest() {
        XCTAssertEqual(scheduledCallUpdateAction(serverScheduleTimestamp: nil, isScheduledStarted: true), .none)
        XCTAssertEqual(scheduledCallUpdateAction(serverScheduleTimestamp: 1000, isScheduledStarted: true), .none)
    }
}

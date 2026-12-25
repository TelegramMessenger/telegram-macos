import HTMLBubblePolicy
import WidgetSandbox
import XCTest
@testable import HTMLBubbles

final class HTMLWidgetHostStopsTests: XCTestCase {
    func testStopsByTheWidgetHostRestartAWidgetThreeTimesAndThenCountAsACrash() {
        for reason in [WidgetHost.backlogReason, WidgetHost.mainTimeReason] {
            var recovery = HTMLWidgetRecovery(hostStops: HTMLWidgetStops.hostStops)
            for _ in 0 ..< 3 {
                XCTAssertEqual(recovery.step(after: reason, restarting: false, at: 1000), .restart, reason)
            }
            XCTAssertEqual(recovery.step(after: reason, restarting: false, at: 1000), .crash, reason)
        }
    }
}

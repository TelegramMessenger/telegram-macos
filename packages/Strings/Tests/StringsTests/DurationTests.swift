import Strings
import XCTest

final class DurationTests: XCTestCase {
    func testOrdinaryDurationsLoseTheirFraction() {
        XCTAssertEqual(0.0.wholeSeconds, 0)
        XCTAssertEqual(5.9.wholeSeconds, 5)
        XCTAssertEqual((-5.9).wholeSeconds, -5)
        XCTAssertEqual(86_400.0.wholeSeconds, 86_400)
    }

    func testDurationsThatAreNotTimesAreLimited() {
        XCTAssertEqual((Double.nan).wholeSeconds, 0)
        XCTAssertEqual((Double.infinity).wholeSeconds, Int(Int32.max))
        XCTAssertEqual(1e30.wholeSeconds, Int(Int32.max))
        XCTAssertEqual((-Double.infinity).wholeSeconds, Int(Int32.min))
        XCTAssertEqual((-1e30).wholeSeconds, Int(Int32.min))
    }

    func testDurationTextOfAFractionMatchesWholeSeconds() {
        for seconds in [0, 7, 59, 60, 754, 3_599, 3_600, 36_061] {
            XCTAssertEqual(String.durationTransformed(elapsed: Double(seconds) + 0.75), String.durationTransformed(elapsed: seconds))
        }
        XCTAssertEqual(String.durationTransformed(elapsed: 754.9), "12:34")
        XCTAssertEqual(String.durationTransformed(elapsed: 3_661.5), "1:01:01")
    }

    func testDurationTextOfABrokenDurationIsStillText() {
        XCTAssertEqual(String.durationTransformed(elapsed: Double.nan), "00:00")
        XCTAssertEqual(String.durationTransformed(elapsed: Double.infinity), "596523:14:07")
        XCTAssertEqual(String.durationTransformed(elapsed: 1e30), "596523:14:07")
    }
}

import Strings
import XCTest

final class DurationTests: XCTestCase {
    func testOrdinaryDurationsLoseTheirFraction() {
        XCTAssertEqual(Int(wholeSeconds: 0), 0)
        XCTAssertEqual(Int(wholeSeconds: 5.9), 5)
        XCTAssertEqual(Int(wholeSeconds: -5.9), -5)
        XCTAssertEqual(Int(wholeSeconds: 86_400), 86_400)
    }

    func testDurationsThatAreNotTimesAreLimited() {
        XCTAssertEqual(Int(wholeSeconds: .nan), 0)
        XCTAssertEqual(Int(wholeSeconds: .infinity), Int(Int32.max))
        XCTAssertEqual(Int(wholeSeconds: 1e30), Int(Int32.max))
        XCTAssertEqual(Int(wholeSeconds: -.infinity), Int(Int32.min))
        XCTAssertEqual(Int(wholeSeconds: -1e30), Int(Int32.min))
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

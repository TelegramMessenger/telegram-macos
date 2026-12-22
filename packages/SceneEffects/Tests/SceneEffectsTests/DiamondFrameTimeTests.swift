import Dispatch
import XCTest
@testable import SceneEffects

final class DiamondFrameTimeTests: XCTestCase {
    func testFrameTimeUsesUptimeSecondsAndIsMonotonic() {
        let startTime = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
        let first = diamondFrameTime()
        let second = diamondFrameTime()
        let endTime = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000

        XCTAssertGreaterThanOrEqual(first, startTime)
        XCTAssertGreaterThanOrEqual(second, first)
        XCTAssertLessThanOrEqual(second, endTime)
    }
}

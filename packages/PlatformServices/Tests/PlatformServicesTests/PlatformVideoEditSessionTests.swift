import Foundation
import XCTest
@testable import PlatformServices

final class PlatformVideoEditSessionTests: XCTestCase {
    func testHeadlessHasNoEditSession() {
        XCTAssertNil(Platform.headless().makeVideoEditSession(url: URL(fileURLWithPath: NSTemporaryDirectory() + "no-such-video.mp4")))
    }

    func testTimeRejectsInvalidValues() {
        XCTAssertNil(PlatformVideoTime(ticks: -1, timescale: 30))
        XCTAssertNil(PlatformVideoTime(ticks: 0, timescale: 0))
        XCTAssertEqual(PlatformVideoTime(ticks: 3, timescale: 30)?.ticks, 3)
        XCTAssertNil(PlatformVideoTime(seconds: .nan, timescale: 1000))
        XCTAssertEqual(PlatformVideoTime(seconds: 0.0685, timescale: 1000)?.ticks, 68)
    }
}

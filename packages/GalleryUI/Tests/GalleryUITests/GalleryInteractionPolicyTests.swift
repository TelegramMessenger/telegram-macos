import LoomCore
import XCTest
@testable import GalleryUI
final class GalleryInteractionPolicyTests: XCTestCase {
    private let policy = GalleryInteractionPolicy()
    func testGIFQuarterTurnCentersThePlayer() {
        XCTAssertEqual(policy.gifPlayerFrame(size: CGSize(width: 320, height: 180), quarterTurn: true), CGRect(x: 70, y: -70, width: 180, height: 320))
    }
    func testBundledPagerPolicyUsesTheLatestPointerFacts() {
        XCTAssertEqual(policy.decide("pagerClick", 80, 1000, true, false, false, false), "edge")
        XCTAssertEqual(policy.decide("pagerClick", 500, 1000, true, false, false, false), "clearSelection")
        XCTAssertEqual(policy.decide("pagerClick", 500, 1000, false, false, false, false), "dismiss")
    }
    func testBundledVideoPolicySeparatesControlVisibilityFromCursorSideEffects() {
        let flags: Value = ["rootHidden": false, "fullscreen": true, "click": true, "paused": false, "menu": false]
        XCTAssertEqual(policy.decide("videoHover", flags), ["hide": true, "hideCursor": true])
        let menuFlags: Value = ["rootHidden": false, "fullscreen": true, "click": true, "menu": true, "forceHidden": true]
        XCTAssertEqual(policy.decide("videoHover", menuFlags), ["hide": true, "hideCursor": false])
    }
}

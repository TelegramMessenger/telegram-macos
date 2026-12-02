import XCTest
import LoomCore
@testable import GalleryUI

final class GalleryNavigationArrowsTests: XCTestCase {
    func testPreviousArrowShowsWithinTheLeadingEdgeOnly() {
        XCTAssertTrue(GalleryNavigationVisibility(pointerX: 0, width: 1000, hasPrev: true, hasNext: true).prev)
        XCTAssertTrue(GalleryNavigationVisibility(pointerX: 80, width: 1000, hasPrev: true, hasNext: true).prev)
        XCTAssertFalse(GalleryNavigationVisibility(pointerX: 80.5, width: 1000, hasPrev: true, hasNext: true).prev)
        XCTAssertFalse(GalleryNavigationVisibility(pointerX: 0, width: 1000, hasPrev: false, hasNext: true).prev)
    }

    func testNextArrowShowsWithinTheTrailingEdgeOnly() {
        XCTAssertTrue(GalleryNavigationVisibility(pointerX: 1000, width: 1000, hasPrev: true, hasNext: true).next)
        XCTAssertTrue(GalleryNavigationVisibility(pointerX: 920, width: 1000, hasPrev: true, hasNext: true).next)
        XCTAssertFalse(GalleryNavigationVisibility(pointerX: 919.5, width: 1000, hasPrev: true, hasNext: true).next)
        XCTAssertFalse(GalleryNavigationVisibility(pointerX: 1000, width: 1000, hasPrev: true, hasNext: false).next)
    }

    func testMiddleOfThePagerShowsNoArrow() {
        let visibility = GalleryNavigationVisibility(pointerX: 500, width: 1000, hasPrev: true, hasNext: true)
        XCTAssertFalse(visibility.prev)
        XCTAssertFalse(visibility.next)
    }

    func testStatePublishesAvailabilityVisibilityAnimationAndImageSizes() {
        let state = GalleryNavigationState(hasPrev: true, hasNext: false, showPrev: true, showNext: false)
        let value = state.value(animated: true, prevSize: CGSize(width: 20, height: 30), nextSize: CGSize(width: 22, height: 32))
        XCTAssertEqual(value, .record([
            "prev": .bool(true),
            "next": .bool(false),
            "showPrev": .bool(true),
            "showNext": .bool(false),
            "animated": .bool(true),
            "prevWidth": .double(20),
            "prevHeight": .double(30),
            "nextWidth": .double(22),
            "nextHeight": .double(32),
        ]))
    }

    func testStateEqualityTracksEveryPublishedFlag() {
        let base = GalleryNavigationState(hasPrev: true, hasNext: true, showPrev: false, showNext: false)
        var changed = base
        XCTAssertEqual(base, changed)
        changed.showNext = true
        XCTAssertNotEqual(base, changed)
        changed = base
        changed.hasPrev = false
        XCTAssertNotEqual(base, changed)
    }
}

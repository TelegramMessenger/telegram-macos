import Foundation
import XCTest
@testable import PeerInfoLayout

final class PeerMediaPaneScrollTests: XCTestCase {
    func testMediaPageKeepsItsPlaceWhenTheHeaderInsetChanges() {
        let layout = PeerMediaProfilePageLayout(headerOverflow: 64, tabsHeight: 64, cornerRadius: 20)
        XCTAssertEqual(layout.topInset, 128)
        XCTAssertEqual(layout.preservedOffset(0, previousInset: 0), -128)
        XCTAssertEqual(layout.preservedOffset(36, previousInset: 64), -28)
        XCTAssertNil(layout.preservedOffset(36, previousInset: 128))
    }

    func testMediaPageClipFollowsTheHeaderEdge() {
        let layout = PeerMediaProfilePageLayout(headerOverflow: 64, tabsHeight: 64, cornerRadius: 20)
        XCTAssertEqual(layout.maskTop(scrollOffset: -128, blurEnabled: true), 128)
        XCTAssertEqual(layout.maskTop(scrollOffset: 60, blurEnabled: true), -20)
        XCTAssertEqual(layout.maskTop(scrollOffset: 60, blurEnabled: false), 128)
        XCTAssertNil(PeerMediaProfilePageLayout(headerOverflow: nil, tabsHeight: 64, cornerRadius: 20).maskTop(scrollOffset: 0, blurEnabled: true))
    }

    func testScrollHandoffBetweenTheProfileAndItsTabs() {
        func scroll(_ pinned: Bool, _ offset: CGFloat, _ delta: CGFloat, holds: Bool = false) -> PeerMediaPaneScroll {
            PeerMediaPaneScroll(isPinned: pinned, innerOffset: offset, delta: delta, holdsPane: holds)
        }
        XCTAssertEqual(scroll(false, 0, -10).target, .outer)
        XCTAssertFalse(scroll(false, 0, 10).pinsOuter)
        XCTAssertEqual(scroll(true, 0, -10).target, .inner)
        XCTAssertEqual(scroll(true, 40, 10).target, .inner)
        XCTAssertEqual(scroll(false, 40, 10).target, .inner)
        XCTAssertEqual(scroll(true, 0, 10).target, .outer)
        XCTAssertTrue(scroll(true, 0, 10).pinsOuter)
        XCTAssertEqual(scroll(true, 0, 10, holds: true).target, .inner)
        XCTAssertEqual(scroll(true, 0, 0).target, .inner)
    }
}

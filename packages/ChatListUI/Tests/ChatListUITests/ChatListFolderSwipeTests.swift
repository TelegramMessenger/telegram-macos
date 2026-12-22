import StoryStripInput
import XCTest
@testable import ChatListUI

final class ChatListFolderSwipeTests: XCTestCase {
    func testEdgeZonesScaleWithListWidth() {
        let swipe = ChatListFolderSwipe()
        for (width, edge): (CGFloat, CGFloat) in [(180, 36), (300, 60), (500, 100)] {
            let bounds = CGRect(x: 0, y: 0, width: width, height: 600)
            XCTAssertFalse(swipe.startsInCenter(x: edge - 0.01, bounds: bounds))
            XCTAssertTrue(swipe.startsInCenter(x: edge + 0.01, bounds: bounds))
            XCTAssertTrue(swipe.startsInCenter(x: width - edge - 0.01, bounds: bounds))
            XCTAssertFalse(swipe.startsInCenter(x: width - edge + 0.01, bounds: bounds))
        }
    }

    func testOutwardCenterSwipeAtTheEndOfThePagerDoesNotOpenRowActions() {
        let swipe = ChatListFolderSwipe()
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .began, momentum: .none, dx: 0, dy: 0, startsInCenter: true))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .changed, momentum: .none, dx: -30, dy: 3))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .changed, momentum: .none, dx: -6, dy: 40))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .ended, momentum: .none, dx: 0, dy: 0))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .none, momentum: .ended, dx: 0, dy: 0))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .began, momentum: .none, dx: -30, dy: 0))
    }

    func testVerticalScrollAndEdgeRevealPassThrough() {
        let swipe = ChatListFolderSwipe()
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .began, momentum: .none, dx: 2, dy: 6, startsInCenter: true))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .changed, momentum: .none, dx: 80, dy: 2))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .ended, momentum: .none, dx: 0, dy: 0))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .began, momentum: .none, dx: 20, dy: 0))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .changed, momentum: .none, dx: 40, dy: 0))
    }

    func testStationaryAndOtherPhasesKeepConsumingAnActiveSwipe() {
        let swipe = ChatListFolderSwipe()
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .began, momentum: .none, dx: -30, dy: 0, startsInCenter: true))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .stationary, momentum: .none, dx: 0, dy: 0))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .other, momentum: .none, dx: 0, dy: 0))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .changed, momentum: .none, dx: -6, dy: 0))
    }

    func testScrollWithoutPhasesIsNotConsumed() {
        let swipe = ChatListFolderSwipe()
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .none, momentum: .none, dx: -30, dy: 0, startsInCenter: true))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .began, momentum: .none, dx: -30, dy: 0, startsInCenter: true))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .none, momentum: .none, dx: -30, dy: 0))
    }
}

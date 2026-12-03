import AppKit
import XCTest
@testable import StarsUI

final class StarsSceneViewTests: XCTestCase {
    override func setUp() {
        super.setUp()
        StarsTestTheme.install()
    }

    func testFittingSceneMountsOnlyOnceItHasASize() {
        let control = StarsSceneView.hiddenStar(size: .zero)
        XCTAssertTrue(control.subviews.isEmpty)
        control.setFrameSize(CGSize(width: 320, height: 150))
        XCTAssertEqual(control.subviews.count, 1)
        XCTAssertEqual(control.subviews.first?.frame.size, CGSize(width: 320, height: 150))
        control.setFrameSize(CGSize(width: 400, height: 150))
        XCTAssertEqual(control.subviews.count, 1)
        XCTAssertEqual(control.subviews.first?.frame.size, CGSize(width: 400, height: 150))
    }

    func testPassiveScenesLetClicksThrough() {
        let control = StarsSceneView.giftStar(size: CGSize(width: 400, height: 70))
        XCTAssertNil(control.hitTest(CGPoint(x: 10, y: 10)))
    }

    func testCenteredSceneStaysCentredWhenResized() throws {
        let control = StarsSceneView.premiumGift(size: CGSize(width: 400, height: 80))
        let scene = try XCTUnwrap(control.subviews.first)
        XCTAssertEqual(scene.frame.size, CGSize(width: 340, height: 180))
        XCTAssertEqual(scene.frame.origin, CGPoint(x: 30, y: -50))
        control.setFrameSize(CGSize(width: 500, height: 180))
        XCTAssertEqual(scene.frame.origin, CGPoint(x: 80, y: 0))
        XCTAssertEqual(control.subviews.count, 1)
    }
}

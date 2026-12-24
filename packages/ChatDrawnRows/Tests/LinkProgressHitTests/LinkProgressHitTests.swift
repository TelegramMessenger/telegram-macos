import XCTest
import Foundation
import LinkProgressHit

final class LinkProgressHitTests: XCTestCase {
    private let block = NSMakeRect(0, 0, 100, 80)
    private let child = NSMakeRect(10, 10, 30, 20)
    private let point = CGPoint(x: 15, y: 15)

    func testWebpageUsesLastContainingParent() {
        let parent = NSInsetRect(block, 5, 5)
        for id in ["webpage", "webpage:media", "webpage:action"] {
            let anchors = [("webpage", block), ("webpage", parent), (id, child)]
            XCTAssertEqual(LinkProgressHit.resolve(anchors, local: point, pressed: point), .block(id == "webpage" ? child : parent))
        }
        XCTAssertNil(LinkProgressHit.resolve([("webpage:media", child)], local: point, pressed: point))
    }

    func testWebpageParentFollowsCurrentPointOnly() {
        let parent = NSMakeRect(12, 12, 8, 8)
        let other = NSMakeRect(60, 40, 20, 20)
        let anchors = [("webpage", block), ("webpage", parent), ("webpage", other), ("webpage:media", child)]
        XCTAssertEqual(LinkProgressHit.resolve(anchors, local: point, pressed: CGPoint(x: 35, y: 25)), .block(parent))
    }

    func testAWideRowFindsTheButtonUnderThePoint() {
        let button = NSMakeRect(200, 10, 60, 20), inside = CGPoint(x: 220, y: 15), above = CGPoint(x: 220, y: 5)
        XCTAssertEqual(LinkProgressHit.resolve([("markup:1", button)], local: inside, pressed: inside), .button(button))
        XCTAssertNil(LinkProgressHit.resolve([("markup:1", button)], local: above, pressed: above))
    }

    func testLastHitMustAlsoContainPress() {
        let anchors = [("markup:1", block), ("markup:2", child)]
        XCTAssertEqual(LinkProgressHit.resolve(anchors, local: point, pressed: point), .button(child))
        XCTAssertNil(LinkProgressHit.resolve(anchors, local: point, pressed: CGPoint()))
        XCTAssertNil(LinkProgressHit.resolve(anchors, local: CGPoint(x: 100, y: 15), pressed: point))
        XCTAssertNil(LinkProgressHit.resolve(anchors + [("other", child)], local: point, pressed: point))
        XCTAssertNil(LinkProgressHit.resolve([], local: point, pressed: point))
    }
}

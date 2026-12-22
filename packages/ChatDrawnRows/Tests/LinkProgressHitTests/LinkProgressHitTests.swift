import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import LinkProgressHit

final class LinkProgressHitTests: XCTestCase {
    private let block = CGRect(x: 0, y: 0, width: 100, height: 80)
    private let child = CGRect(x: 10, y: 10, width: 30, height: 20)
    private let point = CGPoint(x: 15, y: 15)

    func testWebpageUsesLastContainingParent() {
        let parent = block.insetBy(dx: 5, dy: 5)
        for id in ["webpage", "webpage:media", "webpage:action"] {
            let anchors = [("webpage", block), ("webpage", parent), (id, child)]
            XCTAssertEqual(LinkProgressHit.resolve(anchors, local: point, pressed: point), .block(id == "webpage" ? child : parent))
        }
        XCTAssertNil(LinkProgressHit.resolve([("webpage:media", child)], local: point, pressed: point))
    }

    func testWebpageParentFollowsCurrentPointOnly() {
        let parent = CGRect(x: 12, y: 12, width: 8, height: 8)
        let other = CGRect(x: 60, y: 40, width: 20, height: 20)
        let anchors = [("webpage", block), ("webpage", parent), ("webpage", other), ("webpage:media", child)]
        XCTAssertEqual(LinkProgressHit.resolve(anchors, local: point, pressed: CGPoint(x: 35, y: 25)), .block(parent))
    }

    func testLastHitMustAlsoContainPress() {
        let anchors = [("markup:1", block), ("markup:2", child)]
        XCTAssertEqual(LinkProgressHit.resolve(anchors, local: point, pressed: point), .button(child))
        XCTAssertNil(LinkProgressHit.resolve(anchors, local: point, pressed: .zero))
        XCTAssertNil(LinkProgressHit.resolve(anchors, local: CGPoint(x: 100, y: 15), pressed: point))
        XCTAssertNil(LinkProgressHit.resolve(anchors + [("other", child)], local: point, pressed: point))
        XCTAssertNil(LinkProgressHit.resolve([], local: point, pressed: point))
    }
}

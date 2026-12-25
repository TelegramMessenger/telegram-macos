import AppKit
import LoomUI
import XCTest
@testable import PrivateCallScreen

extension PeerCallLoomAvatarTests {
    func testAnimatedInsertionSlidesTheGroupUp() throws {
        let source = Source()
        let harness = Harness(source: source, environment: environment)
        let peer = makeUser(id: 305, firstName: "Alice")
        harness.update(peer: peer)
        harness.update(peer: peer, largeVideo: true, animated: true)
        harness.update(peer: peer, animated: true)
        let group = try XCTUnwrap(harness.loomView?.element(withId: "callAvatarGroup"), Self.behaviors[6])
        XCTAssertEqual(group.style.transition, "softGrow@0.01/0.2/spring+y28|shrink@0.01", Self.behaviors[6])
        let layer = try XCTUnwrap(group.renderObject as? CALayer)
        XCTAssertNotNil(layer.animation(forKey: "appear"), Self.behaviors[6])
        let slide = try XCTUnwrap(layer.animation(forKey: "appearOffset") as? CASpringAnimation, Self.behaviors[6])
        XCTAssertTrue(slide.isAdditive, Self.behaviors[6])
        XCTAssertEqual((slide.fromValue as? NSValue)?.pointValue, CGPoint(x: 0, y: 28), Self.behaviors[6])
    }
}

import XCTest
import Cocoa
@testable import StoriesUI

final class StoryCreationBlurGuideTests: XCTestCase {
    private let bounds = CGSize(width: 100, height: 100)

    private func guide(mode: StoryCreationColorSettings.Blur.Mode, size: CGFloat = 0.24, falloff: CGFloat = 0.5, rotation: CGFloat = 0) -> StoryCreationBlurGuide {
        var blur = StoryCreationColorSettings.Blur()
        blur.mode = mode
        blur.size = size
        blur.falloff = falloff
        blur.rotation = rotation
        return StoryCreationBlurGuide(blur: blur, sourceSize: CGSize(width: 100, height: 100), sourceTransform: CGAffineTransform(scaleX: 0.01, y: 0.01))
    }

    func testRadialGuideDrawsTwoRingsAroundTheCenterDot() {
        let radial = guide(mode: .radial)
        let rings = radial.rings(in: bounds)
        XCTAssertEqual(rings.count, 2)
        XCTAssertEqual(rings[1].frame.minX, 26, accuracy: 0.01)
        XCTAssertEqual(rings[1].frame.width, 48, accuracy: 0.01)
        XCTAssertEqual(rings[0].frame.width, 24, accuracy: 0.01)
        XCTAssertTrue(rings[1].path.hasPrefix("M0 0 L0 0 M"))
        XCTAssertTrue(rings[1].path.hasSuffix("M48.00 48.00"))
        let dot = radial.dot(in: bounds)
        XCTAssertEqual(dot.x, 50, accuracy: 0.01)
        XCTAssertEqual(dot.y, 50, accuracy: 0.01)
    }

    func testLinearGuideClipsItsLinesToTheStage() {
        let linear = guide(mode: .linear)
        let rings = linear.rings(in: bounds)
        XCTAssertEqual(rings.count, 2)
        XCTAssertEqual(rings[1].frame.minX, 0, accuracy: 0.01)
        XCTAssertEqual(rings[1].frame.width, 100, accuracy: 0.01)
        XCTAssertEqual(rings[1].frame.minY, 26, accuracy: 0.01)
        XCTAssertEqual(rings[1].frame.height, 48, accuracy: 0.01)
    }

    func testTheHandleIsChosenAtTheMouseDownPoint() {
        let radial = guide(mode: .radial)
        XCTAssertEqual(radial.handle(at: CGPoint(x: 50, y: 50), in: bounds), .center)
        XCTAssertEqual(radial.handle(at: CGPoint(x: 62, y: 50), in: bounds), .inner)
        XCTAssertEqual(radial.handle(at: CGPoint(x: 74, y: 50), in: bounds), .outer)
        XCTAssertNil(radial.handle(at: CGPoint(x: 5, y: 5), in: bounds))
        XCTAssertEqual(guide(mode: .linear).handle(at: CGPoint(x: 5, y: 5), in: bounds), .rotation)
    }

    func testDraggingTheCenterMovesThePositionAndTheOuterRingResizes() {
        let radial = guide(mode: .radial)
        let start = CGPoint(x: 50, y: 50)
        let moved = radial.dragged(StoryCreationBlurGuide.Drag(handle: .center, start: start, blur: radial.blur), to: CGPoint(x: 60, y: 40))
        XCTAssertEqual(moved.position.x, 0.6, accuracy: 0.0001)
        XCTAssertEqual(moved.position.y, 0.4, accuracy: 0.0001)
        let outerStart = CGPoint(x: 74, y: 50)
        let resized = radial.dragged(StoryCreationBlurGuide.Drag(handle: .outer, start: outerStart, blur: radial.blur), to: CGPoint(x: 84, y: 50))
        XCTAssertEqual(resized.size, 0.34, accuracy: 0.0001)
    }

    func testPinchScalesTheSizeAndRotationOnlyTurnsTheLinearBlur() {
        let radial = guide(mode: .radial)
        XCTAssertEqual(radial.magnified(by: 0.5).size, 0.36, accuracy: 0.0001)
        XCTAssertEqual(radial.magnified(by: 100).size, 1.5, accuracy: 0.0001)
        XCTAssertNil(radial.rotated(byDegrees: 10))
        let turned = guide(mode: .linear).rotated(byDegrees: 90)
        XCTAssertEqual(turned?.rotation ?? 0, -.pi / 2, accuracy: 0.0001)
    }
}

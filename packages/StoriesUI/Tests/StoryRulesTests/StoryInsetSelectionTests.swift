import Foundation
import LoomCore
import XCTest
@testable import StoryRules

final class StoryInsetSelectionTests: XCTestCase {
    private let stage = CGSize(width: 360, height: 640)

    func testAnInsetIsHitInsideItsCircle() {
        let inset = StoryNotePlacement(center: CGPoint(x: 0.5, y: 0.5), widthFraction: 0.4)
        XCTAssertTrue(inset.contains(CGPoint(x: 0.5, y: 0.5)))
        XCTAssertTrue(inset.contains(CGPoint(x: 0.69, y: 0.5)))
        XCTAssertFalse(inset.contains(CGPoint(x: 0.71, y: 0.5)))
        XCTAssertTrue(inset.contains(CGPoint(x: 0.5, y: 0.5 + 0.19 * 9 / 16)))
        XCTAssertFalse(inset.contains(CGPoint(x: 0.5, y: 0.5 + 0.21 * 9 / 16)))
        XCTAssertFalse(inset.contains(CGPoint(x: 0.67, y: 0.5 + 0.17 * 9 / 16)))
    }

    func testTheHandlesOfASelectedInsetCanBeGrabbed() throws {
        let document = try StoryStageDocument()
        func grabs(_ inset: StoryNotePlacement, _ angle: CGFloat, constrained: Bool = true) -> Bool {
            let frame = inset.frame(in: stage, constrained: constrained), radius = frame.width / 2 + 10
            document.publish("insetSelection", inset.selection(in: stage, constrained: constrained))
            return document.decide("hitsHandle", ["x": .double(Double(frame.midX + cos(angle) * radius)), "y": .double(Double(frame.midY + sin(angle) * radius))]) == true
        }
        let inset = StoryNotePlacement(), turned = StoryNotePlacement(widthFraction: 0.5, rotation: .pi / 2)
        XCTAssertEqual([0, CGFloat.pi / 2, .pi].map { grabs(inset, $0) }, [true, false, true])
        XCTAssertEqual([0, CGFloat.pi / 2, .pi, -CGFloat.pi / 2].map { grabs(turned, $0) }, [false, true, false, true])
        XCTAssertFalse(grabs(inset, 0, constrained: false))
    }

    func testTheRecordHasTheFrameOfTheInset() {
        let inset = StoryNotePlacement(center: CGPoint(x: 0.5, y: 0.5), widthFraction: 1, rotation: 0.5)
        XCTAssertEqual(inset.selection(in: stage, constrained: true), ["x": 63.0, "y": 203.0, "size": 234.0, "rotation": 0.5, "constrained": true])
        XCTAssertEqual(inset.selection(in: stage, constrained: false), ["x": 0.0, "y": 140.0, "size": 360.0, "rotation": 0.5, "constrained": false])
        XCTAssertEqual(StoryNotePlacement().selection(in: CGSize(width: 0, height: 640), constrained: true), .null)
    }
}

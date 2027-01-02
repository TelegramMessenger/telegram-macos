import Foundation
import XCTest
@testable import StoryRules

final class StoryInsetSelectionTests: XCTestCase {
    private let stage = CGSize(width: 360, height: 640)

    func testSelectionSuppliesTheHandleFrameAndRotation() {
        let inset = StoryNotePlacement()
        for constrained in [true, false] {
            XCTAssertEqual(inset.selection(in: stage, constrained: constrained),
                           ["x": 235.8, "y": .double(130.8 - 54), "size": 108.0, "rotation": 0.0, "constrained": .bool(constrained)])
        }
        let turned = StoryNotePlacement(widthFraction: 0.5, rotation: .pi / 2)
        XCTAssertEqual(turned.selection(in: stage, constrained: true),
                       ["x": 180.0, "y": .double(130.8 - 90), "size": 180.0, "rotation": .double(.pi / 2), "constrained": true])
    }

    func testTheRecordHasTheFrameOfTheInset() {
        let inset = StoryNotePlacement(center: CGPoint(x: 0.5, y: 0.5), widthFraction: 1, rotation: 0.5)
        XCTAssertEqual(inset.selection(in: stage, constrained: true), ["x": 63.0, "y": 203.0, "size": 234.0, "rotation": 0.5, "constrained": true])
        XCTAssertEqual(inset.selection(in: stage, constrained: false), ["x": 0.0, "y": 140.0, "size": 360.0, "rotation": 0.5, "constrained": false])
        XCTAssertEqual(StoryNotePlacement().selection(in: CGSize(width: 0, height: 640), constrained: true), .null)
    }
}

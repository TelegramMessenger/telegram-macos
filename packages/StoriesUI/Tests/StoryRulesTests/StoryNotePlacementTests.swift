import Foundation
import XCTest
@testable import StoryRules

final class StoryNotePlacementTests: XCTestCase {
    func testNoteFramesOnCanvasAndImage() {
        let image = CGRect(x: 10, y: 20, width: 1000, height: 2000)
        let frame = StoryNotePlacement().drawnFrame(in: image)
        XCTAssertEqual(frame.origin.x, 665, accuracy: 0.0001)
        XCTAssertEqual(frame.origin.y, 1461.25, accuracy: 0.0001)
        XCTAssertEqual(frame.size, CGSize(width: 300, height: 300))
    }
}

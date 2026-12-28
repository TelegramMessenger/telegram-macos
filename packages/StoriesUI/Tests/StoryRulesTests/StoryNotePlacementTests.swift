import Foundation
import XCTest
@testable import StoryRules

final class StoryNotePlacementTests: XCTestCase {
    func testNoteFramesOnCanvasAndImage() {
        let canvas = CGSize(width: 1000, height: 2000)
        let image = CGRect(origin: CGPoint(x: 10, y: 20), size: canvas)
        let center = CGPoint(x: 0.5, y: 0.5)
        let dragging = StoryNotePlacement(center: CGPoint(x: 1, y: 0), widthFraction: 0.8)
        let invalid = StoryNotePlacement(center: CGPoint(x: CGFloat.nan, y: CGFloat.infinity), widthFraction: .nan)
        let cases: [(CGRect, CGFloat, CGFloat, CGFloat)] = [
            (StoryNotePlacement().frame(in: canvas), 655, 258.75, 300),
            (StoryNotePlacement(center: CGPoint(x: 2, y: -1)).frame(in: canvas), 700, 0, 300),
            (StoryNotePlacement(center: center, widthFraction: 0.01).frame(in: canvas), 425, 925, 150),
            (StoryNotePlacement(center: center, widthFraction: 3).frame(in: canvas), 175, 675, 650),
            (StoryNotePlacement(center: center, widthFraction: 0.5).frame(in: CGSize(width: 1000, height: 200)), 400, 0, 200),
            (dragging.frame(in: canvas, constrained: false), 600, -400, 800),
            (invalid.frame(in: canvas), 655, 258.75, 300),
            (StoryNotePlacement().frame(in: CGSize(width: 0, height: 100)), 0, 0, 0),
            (StoryNotePlacement().drawnFrame(in: image), 665, 1461.25, 300)
        ]
        for (frame, x, y, size) in cases {
            XCTAssertEqual(frame.origin.x, x, accuracy: 0.0001, "\(frame)")
            XCTAssertEqual(frame.origin.y, y, accuracy: 0.0001, "\(frame)")
            XCTAssertEqual(frame.size.width, size, accuracy: 0.0001, "\(frame)")
            XCTAssertEqual(frame.size.height, size, accuracy: 0.0001, "\(frame)")
        }
    }
}

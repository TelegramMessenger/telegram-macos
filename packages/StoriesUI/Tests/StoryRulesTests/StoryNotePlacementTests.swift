import Foundation
import XCTest
@testable import StoryRules

final class StoryNotePlacementTests: XCTestCase {
    private let canvas = CGSize(width: 1000, height: 2000)

    private func assertFrame(_ frame: CGRect, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, line: UInt = #line) {
        XCTAssertEqual(frame.origin.x, x, accuracy: 0.0001, line: line)
        XCTAssertEqual(frame.origin.y, y, accuracy: 0.0001, line: line)
        XCTAssertEqual(frame.size.width, size, accuracy: 0.0001, line: line)
        XCTAssertEqual(frame.size.height, size, accuracy: 0.0001, line: line)
    }

    func testANewNoteSitsAtTheTopRight() {
        assertFrame(StoryNotePlacement().frame(in: canvas), 655, 258.75, 300)
    }

    func testTheNoteStaysInsideTheCanvas() {
        assertFrame(StoryNotePlacement(center: CGPoint(x: 2, y: -1)).frame(in: canvas), 700, 0, 300)
    }

    func testTheNoteSizeIsLimited() {
        let center = CGPoint(x: 0.5, y: 0.5)
        assertFrame(StoryNotePlacement(center: center, widthFraction: 0.01).frame(in: canvas), 425, 925, 150)
        assertFrame(StoryNotePlacement(center: center, widthFraction: 3).frame(in: canvas), 175, 675, 650)
        assertFrame(StoryNotePlacement(center: center, widthFraction: 0.5).frame(in: CGSize(width: 1000, height: 200)), 400, 0, 200)
    }

    func testWhileDraggedTheNoteMayLeaveTheCanvas() {
        let placement = StoryNotePlacement(center: CGPoint(x: 1, y: 0), widthFraction: 0.8)
        assertFrame(placement.frame(in: canvas, constrained: false), 600, -400, 800)
    }

    func testBrokenNumbersFallBackToTheDefaults() {
        let placement = StoryNotePlacement(center: CGPoint(x: CGFloat.nan, y: CGFloat.infinity), widthFraction: .nan)
        assertFrame(placement.frame(in: canvas), 655, 258.75, 300)
    }

    func testAnEmptyCanvasHasNoFrame() {
        assertFrame(StoryNotePlacement().frame(in: CGSize(width: 0, height: 100)), 0, 0, 0)
    }

    func testTheDrawnFrameCountsFromTheBottomOfTheImage() {
        let image = CGRect(origin: CGPoint(x: 10, y: 20), size: canvas)
        assertFrame(StoryNotePlacement().drawnFrame(in: image), 665, 1461.25, 300)
    }
}

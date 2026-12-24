import Foundation
import XCTest
@testable import AssistantMotion

final class AIFloatingMovedClickTests: XCTestCase {
    private let full = CGRect(x: 0, y: 0, width: 1512, height: 944)
    private let panel = CGRect(x: 1022, y: 40, width: 434, height: 638)
    private let switcher = CGPoint(x: 1380, y: 650)
    private lazy var compact = AIFloatingViewport.rect(.init(space: full, bubbleCenter: switcher, soap: false, panel: panel, animating: false))

    func testQuartzPointBecomesCocoaScreenPoint() {
        XCTAssertEqual(AIFloatingClickPolicy.screenPoint(quartz: CGPoint(x: 10, y: 20), primaryHeight: 900), CGPoint(x: 10, y: 880))
    }

    func testLocationMatchingTheCurrentFrameStays() {
        XCTAssertNil(AIFloatingClickPolicy.movedLocation(stored: CGPoint(x: 398, y: 650), screen: switcher, frame: compact))
    }

    func testLocationMeasuredAgainstTheOldFrameMovesIntoTheNewOne() {
        XCTAssertEqual(AIFloatingClickPolicy.movedLocation(stored: switcher, screen: switcher, frame: compact), CGPoint(x: 398, y: 650))
    }

    func testClickOnThePanelMeasuredAgainstTheOldFrameNoLongerClosesIt() {
        let stale = CGPoint(x: compact.minX + switcher.x, y: compact.minY + switcher.y)
        XCTAssertEqual(AIFloatingClickPolicy.decide(.init(source: .overlay, point: stale, panel: panel)), .close(swallow: true))
        let moved = AIFloatingClickPolicy.movedLocation(stored: switcher, screen: switcher, frame: compact) ?? switcher
        let placed = CGPoint(x: compact.minX + moved.x, y: compact.minY + moved.y)
        XCTAssertEqual(AIFloatingClickPolicy.decide(.init(source: .overlay, point: placed, panel: panel, hitsPanel: panel.contains(placed))), .pass)
    }

    func testCompactViewportOnAFlippedSecondaryScreen() {
        XCTAssertEqual(compact, CGRect(x: 982, y: 0, width: 514, height: 728))
        let window = AIFloatingViewport.screenFrame(compact, space: full.offsetBy(dx: -1512, dy: 80), flipped: true)
        XCTAssertEqual(window, CGRect(x: -530, y: 296, width: 514, height: 728))
    }
}

import Foundation
import XCTest
@testable import PlatformServices

final class PlatformGeometryTests: XCTestCase {
    func testReversedFramesAndTouchingEdges() {
        let reversed = NSMakeRect(4, 3, -4, -3), bounds = NSMakeRect(0, 0, 4, 3)
        XCTAssertTrue(NSEqualRects(reversed.normalized, bounds))
        let range = NSRange(location: 1, length: 2)
        XCTAssertEqual(PlatformTextFragment(range: range, rect: reversed), PlatformTextFragment(range: range, rect: bounds))
    }

    func testARectangleCoversItsNearEdgesOnly() {
        for rect in [NSMakeRect(20, 5, 10, 8), NSMakeRect(-20, 5, 10, 8), NSMakeRect(5, -20, 10, 8)] {
            let near = rect.origin, far = CGPoint(x: NSMaxX(rect), y: NSMaxY(rect))
            let inside = [near, CGPoint(x: far.x - 1, y: near.y), CGPoint(x: near.x, y: far.y - 1)]
            let outside = [CGPoint(x: near.x - 1, y: near.y), CGPoint(x: near.x, y: near.y - 1), CGPoint(x: far.x, y: near.y), CGPoint(x: near.x, y: far.y)]
            XCTAssertEqual(inside.map(rect.covers), [true, true, true], "\(rect)")
            XCTAssertEqual(outside.map(rect.covers), [false, false, false, false], "\(rect)")
            #if canImport(CoreGraphics)
            for point in inside + outside { XCTAssertEqual(rect.covers(point), NSPointInRect(point, rect)) }
            #endif
        }
        XCTAssertFalse(CGRect.missing.covers(CGPoint()))
    }

    func testNormalizedRectanglesPreserveNullAndInfiniteBounds() {
        XCTAssertTrue(CGRect.missing.normalized.isMissing)
        #if canImport(CoreGraphics)
        for frame in [.missing, .infinite, CGRect(), NSMakeRect(0, .infinity, 4, 3), NSMakeRect(4, 3, -4, -3), NSMakeRect(-1, 0, 1, 2)] {
            XCTAssertTrue(NSEqualRects(frame.normalized, frame.standardized))
        }
        #endif
    }
}

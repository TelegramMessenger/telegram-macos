import Foundation
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import PlatformServices

final class PlatformGeometryTests: XCTestCase {
    func testReversedFramesAndTouchingEdges() {
        let reversed = NSMakeRect(4, 3, -4, -3), bounds = NSMakeRect(0, 0, 4, 3)
        XCTAssertTrue(NSEqualRects(reversed.normalized, bounds))
        XCTAssertTrue(NSEqualRects(reversed.clipped(to: NSMakeRect(-1, 0, 1, 2)), NSMakeRect(0, 0, 0, 2)))
        XCTAssertTrue(reversed.clipped(to: NSMakeRect(7, 7, 1, 1)).isMissing)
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
        XCTAssertTrue(CGRect.unbounded.covers(CGPoint(x: 20, y: 5)))
    }

    func testRectangleOperationsPreserveNullAndInfiniteBounds() {
        let frames: [CGRect] = [.missing, .unbounded, CGRect(), NSMakeRect(0, .infinity, 4, 3), NSMakeRect(4, 3, -4, -3),
                                NSMakeRect(-1, 0, 1, 2), NSMakeRect(2.25, -1, 2, 3), NSMakeRect(7, 7, 1, 1)]
        for frame in frames {
            XCTAssertTrue(frame.clipped(to: .missing).isMissing)
            XCTAssertTrue(NSEqualRects(frame.combined(with: .missing), frame.isMissing ? .missing : frame))
            #if canImport(CoreGraphics)
            XCTAssertTrue(NSEqualRects(frame.normalized, frame.standardized))
            for other in frames {
                XCTAssertTrue(NSEqualRects(frame.combined(with: other), frame.union(other)), "\(frame) ∪ \(other)")
                XCTAssertTrue(NSEqualRects(frame.clipped(to: other), frame.intersection(other)), "\(frame) ∩ \(other)")
            }
            #endif
        }
    }
}

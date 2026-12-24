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

    func testAFrameCoversItsNearEdgesOnly() {
        let frame = NSMakeRect(1000, -10, 100, 50)
        for (x, y, expected) in [(1050, 10, true), (1000, -10, true), (1100, 10, false), (1050, 40, false), (1050, 500, false), (999, 10, false), (1050, -11, false)] as [(CGFloat, CGFloat, Bool)] {
            XCTAssertEqual(frame.covers(CGPoint(x: x, y: y)), expected, "\(x) \(y)")
            XCTAssertEqual(NSMakeRect(1100, 40, -100, -50).covers(CGPoint(x: x, y: y)), expected, "\(x) \(y)")
        }
        XCTAssertFalse(CGRect.missing.covers(.zero))
        XCTAssertFalse(CGRect.zero.covers(.zero))
        XCTAssertTrue(CGRect.unbounded.covers(.zero))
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

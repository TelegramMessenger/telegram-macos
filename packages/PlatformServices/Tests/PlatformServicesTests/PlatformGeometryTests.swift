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

import XCTest
@testable import HTMLBubbles

final class CheckedBytesTests: XCTestCase {
    func testBodyTagScanHandlesShortAndBoundaryInputs() {
        XCTAssertFalse(HTMLBubbleState.containsBodyTag(""))
        XCTAssertFalse(HTMLBubbleState.containsBodyTag("<"))
        XCTAssertFalse(HTMLBubbleState.containsBodyTag("<bod"))
        XCTAssertTrue(HTMLBubbleState.containsBodyTag("<body"))
        XCTAssertTrue(HTMLBubbleState.containsBodyTag("<BoDy class=x>"))
        XCTAssertTrue(HTMLBubbleState.containsBodyTag("<<bod<body"))
        XCTAssertTrue(HTMLBubbleState.containsBodyTag(String(repeating: "x", count: 10_000) + "<body"))
        XCTAssertFalse(HTMLBubbleState.containsBodyTag(String(repeating: "<bod", count: 2_000)))
        XCTAssertFalse(HTMLBubbleState.containsBodyTag("<bodу"))
        XCTAssertTrue(HTMLBubbleState.containsBodyTag("привет<body>"))
    }

    func testCompressedSizeHandlesEmptyTinyAndLargeInputs() {
        XCTAssertEqual(HTMLWidgetPayload.compressedSize([]), 0)
        XCTAssertGreaterThan(HTMLWidgetPayload.compressedSize([1]), 0)
        let repetitive = [UInt8](repeating: 7, count: 1_000_000)
        XCTAssertLessThan(HTMLWidgetPayload.compressedSize(repetitive), 10_000)
        var random = [UInt8](repeating: 0, count: 4096)
        var state: UInt32 = 1
        for index in random.indices {
            state = state &* 1_664_525 &+ 1_013_904_223
            random[index] = UInt8(truncatingIfNeeded: state >> 24)
        }
        XCTAssertGreaterThanOrEqual(HTMLWidgetPayload.compressedSize(random), 4000)
    }

    func testAppFootprintReadsTheVMInfoField() {
        let footprint = HTMLProcessUsage.appFootprint()
        XCTAssertGreaterThan(footprint, 1_000_000)
        XCTAssertLessThan(footprint, 1 << 40)
    }
}

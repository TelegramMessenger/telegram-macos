import XCTest
@testable import HTMLBubbles

final class CheckedBytesTests: XCTestCase {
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
}

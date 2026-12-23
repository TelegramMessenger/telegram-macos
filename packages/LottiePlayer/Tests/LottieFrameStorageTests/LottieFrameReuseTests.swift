import XCTest
@testable import LottieFrameStorage

final class LottieFrameReuseTests: XCTestCase {
    func testHitsAdvanceTheFrameWithoutDecodingOrComparingTheBufferTail() {
        var cache = LottieFrameReuse(enabled: true)
        var decodes = 0
        func read(_ frame: Int, after previous: Int?, _ bytes: [UInt8], count: Int = 2) -> LottieCachedFrame? {
            cache.read(frame: frame, previousFrame: previous, compressed: (bytes, count)) { bytes, count in
                decodes += 1
                return Array(bytes.prefix(count))
            }
        }

        XCTAssertEqual(read(3, after: nil, [1, 2, 0]), .decoded([1, 2]))
        XCTAssertEqual(read(8, after: 3, [1, 2, 9]), .sameAsPrevious)
        XCTAssertEqual(read(1, after: 8, [1, 2]), .sameAsPrevious)
        XCTAssertEqual(decodes, 1)
        XCTAssertEqual(read(2, after: 8, [1, 2]), .decoded([1, 2]))
        XCTAssertEqual(read(3, after: nil, [1, 2]), .decoded([1, 2]))
        XCTAssertEqual(read(4, after: 3, [1, 3]), .decoded([1, 3]))
        XCTAssertEqual(read(5, after: 4, [1, 3], count: 1), .decoded([1]))
        XCTAssertEqual(read(6, after: 5, [1, 3]), .decoded([1, 3]))
        XCTAssertEqual(decodes, 6)
    }

    func testMissingAndUndecodableFramesBreakReuse() {
        var cache = LottieFrameReuse(enabled: true)
        XCTAssertEqual(cache.read(frame: 1, previousFrame: nil, compressed: ([1], 1)) { _, _ in [8] }, .decoded([8]))
        XCTAssertNil(cache.read(frame: 2, previousFrame: 1, compressed: nil) { _, _ in [8] })
        XCTAssertEqual(cache.read(frame: 3, previousFrame: 1, compressed: ([1], 1)) { _, _ in [8] }, .decoded([8]))
        XCTAssertNil(cache.read(frame: 4, previousFrame: 3, compressed: ([2], 1)) { _, _ in nil })
        XCTAssertEqual(cache.read(frame: 5, previousFrame: 3, compressed: ([1], 1)) { _, _ in [8] }, .decoded([8]))
    }

    func testDisabledComparisonAlwaysDecodes() {
        var cache = LottieFrameReuse(enabled: false)
        for frame in 1 ... 3 {
            XCTAssertEqual(cache.read(frame: frame, previousFrame: frame - 1, compressed: ([1], 1)) { _, _ in [8] }, .decoded([8]))
        }
    }
}

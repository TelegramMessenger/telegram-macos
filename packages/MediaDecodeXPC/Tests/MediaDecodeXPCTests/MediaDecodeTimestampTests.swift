import MediaDecodeXPC
import XCTest

final class MediaDecodeTimestampTests: XCTestCase {
    func testEqualityAcrossTimescalesAndSignedOrdering() throws {
        let half = try XCTUnwrap(MediaDecodeTimestamp(value: 1, timescale: 2))
        let fractional = try XCTUnwrap(MediaDecodeTimestamp(value: 15_000, timescale: 30_000))
        let beforeZero = try XCTUnwrap(MediaDecodeTimestamp(value: -1_001, timescale: 30_000))
        let afterZero = try XCTUnwrap(MediaDecodeTimestamp(value: 1_001, timescale: 30_000))
        XCTAssertEqual(half, fractional)
        XCTAssertLessThan(beforeZero, .zero)
        XCTAssertLessThan(.zero, afterZero)
    }

    func testComparisonKeepsSingleTicksWhenCrossProductsExceedInt64() throws {
        let scale = Int32.max
        let tick = Int64(scale) * Int64(scale - 1)
        let first = try XCTUnwrap(MediaDecodeTimestamp(value: tick, timescale: scale))
        let next = try XCTUnwrap(MediaDecodeTimestamp(value: tick + 1, timescale: scale))
        let equalFirst = try XCTUnwrap(MediaDecodeTimestamp(value: Int64(scale - 1) * Int64(scale - 1), timescale: scale - 1))
        XCTAssertEqual(first.seconds, next.seconds)
        XCTAssertEqual(equalFirst, first)
        XCTAssertLessThan(equalFirst, next)
    }

    func testRejectsNonpositiveTimescales() {
        XCTAssertNil(MediaDecodeTimestamp(value: 10, timescale: 0))
        XCTAssertNil(MediaDecodeTimestamp(value: 10, timescale: -1))
    }

    func testEpochPrecedesTickComparison() throws {
        let next = try XCTUnwrap(MediaDecodeTimestamp(value: -1, timescale: 2, epoch: 1))
        let previous = try XCTUnwrap(MediaDecodeTimestamp(value: 0, timescale: 1, epoch: -1))
        XCTAssertNotEqual(previous, .zero)
        XCTAssertLessThan(previous, .zero)
        XCTAssertLessThan(.zero, next)
    }
}

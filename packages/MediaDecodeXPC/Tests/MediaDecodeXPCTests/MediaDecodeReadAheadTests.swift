import XCTest
@testable import MediaDecodeServer

final class MediaDecodeReadAheadTests: XCTestCase {
    func testOpenAndConsumptionOverlapExactlyOneNativeRead() {
        var reads = 0
        let buffer = MediaDecodeReadAhead<Int>(read: { reads += 1; return (1, reads) }, release: { _ in })
        buffer.prefetch()
        buffer.prefetch()
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(buffer.take().1, 1)
        XCTAssertEqual(reads, 1)
        buffer.prefetch()
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(buffer.take().1, 2)
    }

    func testSeekAndCloseReleaseUndeliveredNativeOutputOnce() {
        var reads = 0
        var released: [Int] = []
        let buffer = MediaDecodeReadAhead<Int>(read: { reads += 1; return (1, reads) }, release: { released.append($0) })
        buffer.prefetch()
        buffer.reset()
        buffer.reset()
        XCTAssertEqual(released, [1])
        XCTAssertEqual(buffer.take().1, 2)
        XCTAssertEqual(released, [1])
    }

    func testBackpressureIsRetriedWhileEOFAwaitsConsumption() {
        var reads = 0
        let buffer = MediaDecodeReadAhead<Int>(read: { reads += 1; return (reads == 1 ? -2 : 0, 0) }, release: { _ in })
        buffer.prefetch()
        buffer.prefetch()
        buffer.prefetch()
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(buffer.take().0, 0)
    }
}

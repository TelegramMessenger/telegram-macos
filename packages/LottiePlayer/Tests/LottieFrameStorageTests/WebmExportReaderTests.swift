import Foundation
import LottieFrameStorage
import XCTest

final class WebmExportReaderTests: XCTestCase {
    func testCacheHitAndFinishedMissLeaveTheDecoderAtTheFirstFrame() throws {
        let layout = try XCTUnwrap(WebmFrameLayout(size: CGSize(width: 1, height: 1), backingScale: 1) { _, _ in 4 })
        let cached: [UInt8] = [10, 20, 30, 255]
        let first: [UInt8] = [40, 50, 60, 255]
        var frames = [first].makeIterator()
        var reader = WebmExportReader(layout: layout, fps: 60, read: { frames.next() }) { bytes, _, _, _ in Data(bytes) }
        XCTAssertEqual(reader.fps, 30)
        XCTAssertEqual(reader.frame(cached: cached, finished: true), .pixels(cached, fromCache: true))
        XCTAssertEqual(reader.frame(cached: nil, finished: true), .end)
        XCTAssertEqual(reader.frame(cached: nil, finished: false), .pixels(first, fromCache: false))
        XCTAssertEqual(reader.frame(cached: nil, finished: false), .end)
        reader.releaseDecoder()
        XCTAssertEqual(reader.frame(cached: cached, finished: true), .pixels(cached, fromCache: true))
        XCTAssertEqual(reader.frame(cached: nil, finished: false), .unavailable)
    }

    func testMissingImageAndShortConversionDoNotSignalEndOfStream() throws {
        let layout = try XCTUnwrap(WebmFrameLayout(size: CGSize(width: 2, height: 1), backingScale: 2) { _, _ in 20 })
        var samples = [0, 39, 40].makeIterator()
        let reader = WebmExportReader(layout: layout, fps: 24, read: { samples.next() }) { count, width, height, stride in
            XCTAssertEqual([width, height, stride], [4, 2, 20])
            return count == 0 ? nil : Data(count: count)
        }
        XCTAssertEqual(reader.fps, 24)
        XCTAssertEqual(reader.frame(cached: nil, finished: false), .unavailable)
        XCTAssertEqual(reader.frame(cached: nil, finished: false), .unavailable)
        XCTAssertEqual(reader.frame(cached: nil, finished: false), .pixels([UInt8](repeating: 0, count: 40), fromCache: false))
        XCTAssertEqual(reader.frame(cached: nil, finished: false), .end)
    }
}

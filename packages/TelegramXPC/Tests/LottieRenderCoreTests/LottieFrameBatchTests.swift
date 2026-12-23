import XCTest
import LottieRenderCore

final class LottieFrameBatchTests: XCTestCase {
    private func batch(_ frame: Int32, count: Int32, step: Int32 = 1, height: Int32 = 1) -> LottieFrameBatch? {
        LottieFrameBatch(frame: frame, count: count, step: step, width: 1, height: height, bytesPerRow: 1024)
    }

    func testBatchBudgetAndBounds() {
        let rows = Int32(LottieRenderLimits.batchByteBudget / 2 / 1024)
        XCTAssertEqual(batch(0, count: 2, height: rows)?.byteCount, LottieRenderLimits.batchByteBudget)
        XCTAssertNil(batch(0, count: 2, height: rows + 1))
        XCTAssertNotNil(batch(0, count: 1, height: rows * 2 + 1))
        for count: Int32 in [.min, 0, LottieRenderLimits.maximumBatchFrames + 1, .max] {
            XCTAssertNil(batch(0, count: count), "count \(count)")
        }
        for step: Int32 in [.min, 0, LottieRenderLimits.maximumBatchStep + 1, .max] {
            XCTAssertNil(batch(0, count: 2, step: step), "step \(step)")
        }
        XCTAssertNil(batch(-1, count: 1))
        XCTAssertNil(batch(.max, count: 1))
        XCTAssertNil(batch(LottieRenderLimits.maximumFrameIndex, count: 2))
    }

    func testStridedFramesAndPaddedOffsets() throws {
        let request = try XCTUnwrap(batch(3, count: 3, step: 2))
        var frames: [Int32] = [], offsets: [Int] = []
        XCTAssertTrue(request.render(start: 3, end: 7) { frame, offset in
            frames.append(frame)
            offsets.append(offset)
            return true
        })
        XCTAssertEqual(frames, [3, 5, 7])
        XCTAssertEqual(offsets, [0, 1024, 2048])
        XCTAssertFalse(request.render(start: 4, end: 8) { _, _ in XCTFail(); return true })
        XCTAssertFalse(request.render(start: 0, end: 6) { _, _ in XCTFail(); return true })
        XCTAssertEqual((2 ... 8).map { request.offset(of: $0, width: 1, height: 1, bytesPerRow: 1024) }, [nil, 0, nil, 1024, nil, 2048, nil])
        XCTAssertNil(request.offset(of: 3, width: 1, height: 1, bytesPerRow: 1028))
    }

    func testFailedBatchReportsNoFramesAndStopsDrawing() throws {
        let request = try XCTUnwrap(batch(0, count: 3))
        var attempted: [Int32] = []
        XCTAssertFalse(request.render(start: 0, end: 3) { frame, _ in
            attempted.append(frame)
            return frame != 1
        })
        XCTAssertEqual(attempted, [0, 1])
    }
}

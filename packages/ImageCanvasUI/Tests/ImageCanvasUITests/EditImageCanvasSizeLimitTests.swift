import AVFoundation
import XCTest
@testable import ImageCanvasUI

final class EditImageCanvasSizeLimitTests: XCTestCase {
    private func write(frames: Int, limit: Int64, prepared: () -> Void = {}, cancelled: () -> Bool = { false }) throws -> URL? {
        let image = try canvasBitmap(64, 64, opaque: true)
        return editImageCanvasWriteVideo(size: CGSize(width: 64, height: 64), frameCount: frames, fps: 30, bitRate: 1_500_000, keyFrameInterval: 3,
                                         maximumBytes: limit, isCancelled: cancelled, prepare: { range in
            if range.lowerBound == 0 { prepared() }
            return Array(range)
        }, render: { _ in image })
    }

    private func films() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory()))?.filter { $0.hasPrefix("edited_") } ?? [])
    }

    func testTheRateIsTheAskedOneOrTheOneThatFitsTheLimit() {
        XCTAssertEqual(editImageCanvasBitRate(1_500_000, fitting: nil, seconds: 20), 1_500_000)
        XCTAssertEqual(editImageCanvasBitRate(1_500_000, fitting: 2 * 1024 * 1024, seconds: 2), 1_500_000)
        XCTAssertEqual(editImageCanvasBitRate(1_500_000, fitting: 2 * 1024 * 1024, seconds: 20), 754_974)
        XCTAssertEqual(editImageCanvasBitRate(1_500_000, fitting: 100, seconds: 20), 1000)
    }

    func testAFileOverTheLimitAsksForALowerRateAndOneWithinItDoesNot() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(count: 3000).write(to: url)
        XCTAssertNil(editImageCanvasLowerBitRate(1_000_000, of: url, fitting: nil))
        XCTAssertNil(editImageCanvasLowerBitRate(1_000_000, of: url, fitting: 3000))
        XCTAssertEqual(editImageCanvasLowerBitRate(1_000_000, of: url, fitting: 1500), 450_000)
        XCTAssertEqual(editImageCanvasLowerBitRate(1000, of: url, fitting: 100), 1000)
    }

    func testAFilmWithinTheLimitIsWrittenOnce() throws {
        var tries = 0
        let url = try XCTUnwrap(write(frames: 30, limit: 2 * 1024 * 1024, prepared: { tries += 1 }))
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(tries, 1)
    }

    func testAFilmThatNeverFitsStopsAfterThreeTriesAndLeavesNoFile() throws {
        let before = films()
        var tries = 0
        XCTAssertNil(try write(frames: 30, limit: 100, prepared: { tries += 1 }))
        XCTAssertEqual(tries, 3)
        XCTAssertEqual(films(), before)
    }

    func testCancellingBetweenTriesWritesNoMore() throws {
        let before = films()
        var tries = 0
        XCTAssertNil(try write(frames: 1, limit: 100, prepared: { tries += 1 }, cancelled: { tries > 0 }))
        XCTAssertEqual(tries, 1)
        XCTAssertEqual(films(), before)
    }

    func testAFilmThatEndsEarlyIsFinishedWithTheFramesItHas() throws {
        let image = try canvasBitmap(64, 64, opaque: true)
        var shown = 0
        let url = try XCTUnwrap(editImageCanvasWriteVideo(size: CGSize(width: 64, height: 64), frameCount: 60, isCancelled: { false }, prepare: { range in
            let frames = Array(range.prefix(max(0, 15 - shown)))
            shown += frames.count
            return frames
        }, render: { _ in image }))
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(AVURLAsset(url: url).duration.seconds, 0.5, accuracy: 0.001)
    }
}

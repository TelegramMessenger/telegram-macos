import LottieRenderCore
import XCTest

final class LottieRenderLimitTests: XCTestCase {
    func testFrameValidationAtThePublishedLimits() {
        typealias Limits = LottieRenderLimits
        let side = Limits.maximumSide
        let row = side * 4
        let rows = Int32(Limits.maximumFrameBytes / Int(row))
        let paddedRow = Int32(Limits.maximumRowBytes)
        let paddedRows = Int32(Limits.maximumFrameBytes / Limits.maximumRowBytes)
        XCTAssertEqual(Int(rows) * Int(row), Limits.maximumFrameBytes)
        let cases: [(name: String, width: Int32, height: Int32, bytesPerRow: Int32, valid: Bool)] = [
            ("exact byte budget", side, rows, row, true),
            ("one row over the byte budget", side, rows + 1, row, false),
            ("widest rows within the byte budget", side, paddedRows, paddedRow, true),
            ("widest rows one row over the byte budget", side, paddedRows + 1, paddedRow, false),
            ("maximum side", side, 1, row, true),
            ("width over the maximum side", side + 1, 1, (side + 1) * 4, false),
            ("height over the maximum side", 1, side + 1, 4, false),
            ("zero width", 0, 1, 4, false),
            ("zero height", 1, 0, 4, false),
            ("negative width", -1, 1, 4, false),
            ("negative height", 1, -1, 4, false),
            ("tight row", 100, 1, 400, true),
            ("short row", 100, 1, 396, false),
            ("misaligned stride", 100, 1, 402, false),
            ("widest stride", 1, 1, paddedRow, true),
            ("stride over the row limit", 1, 1, paddedRow + 4, false),
            ("negative stride", 1, 1, -4, false),
        ]
        for item in cases {
            XCTAssertEqual(Limits.isValidFrame(width: item.width, height: item.height, bytesPerRow: item.bytesPerRow), item.valid, item.name)
        }
    }

    func testTimingValidationAtThePublishedLimits() {
        typealias Limits = LottieRenderLimits
        let slowest = Limits.frameRates.lowerBound
        let fastest = Limits.frameRates.upperBound
        let last = Limits.maximumFrameIndex
        let cases: [(name: String, start: Int32, end: Int32, fps: Int32, valid: Bool)] = [
            ("slowest frame rate", 0, 30, slowest, true),
            ("fastest frame rate", 0, 30, fastest, true),
            ("just below the slowest frame rate", 0, 30, slowest - 1, false),
            ("just above the fastest frame rate", 0, 30, fastest + 1, false),
            ("negative frame rate", 0, 30, -30, false),
            ("single frame", 5, 5, 30, true),
            ("last allowed end index", 0, last, 30, true),
            ("excessive end index", 0, last + 1, 30, false),
            ("start at the last allowed index", last, last, 30, true),
            ("reversed frames", 10, 9, 30, false),
            ("negative start", -1, 30, 30, false),
            ("extreme values", Int32.min, Int32.max, Int32.max, false),
        ]
        for item in cases {
            XCTAssertEqual(Limits.isValidTiming(start: item.start, end: item.end, fps: item.fps), item.valid, item.name)
        }
    }
}

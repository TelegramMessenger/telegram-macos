import XCTest
@testable import MediaDecodeServer

final class MediaDecodeFramePlanTests: XCTestCase {
    func testFitPreservesDecoderRoundingAndNeverUpscales() {
        let fit = MediaDecodeFramePlan.fit
        let size = CGSize(width: 1280, height: 720)
        XCTAssertEqual(fit(size, CGSize(width: 640, height: 360))?.size, CGSize(width: 640, height: 359))
        XCTAssertEqual(fit(CGSize(width: 720, height: 1280), CGSize(width: 360, height: 640))?.size, CGSize(width: 360, height: 640))
        XCTAssertEqual(fit(CGSize(width: 720, height: 1280), CGSize(width: 361, height: 640))?.size, CGSize(width: 359, height: 640))
        XCTAssertEqual(fit(size, CGSize(width: 2048, height: 2048))?.size, size)
        XCTAssertEqual(fit(CGSize(width: 1, height: 8192), size)?.size, CGSize(width: 1, height: 720))
        for value in [CGFloat.nan, .infinity, -.infinity, 0, -1] {
            XCTAssertNil(fit(CGSize(width: value, height: 1), size))
            XCTAssertNil(fit(size, CGSize(width: 1, height: value)))
        }
        let huge = CGSize(width: CGFloat.greatestFiniteMagnitude, height: 1)
        XCTAssertNil(fit(huge, huge))
    }

    func testTransferDimensionsFollowTheUnrotatedAxes() {
        func plan(_ output: CGSize, _ format: MediaDecodeFramePlan.Format = .videoRangeNV12, diagonal: Double = 0) -> MediaDecodeFramePlan? {
            MediaDecodeFramePlan(width: 640, height: 360, output: output, format: format, a: diagonal, b: -1, c: 1, d: diagonal)
        }
        let full = CGSize(width: 360, height: 640), half = CGSize(width: 180, height: 320)
        XCTAssertEqual(plan(full)?.conversion, .orientedNV12(rotated: true, resample: true))
        XCTAssertEqual(plan(half)?.conversion, .orientedNV12(rotated: true, resample: false))
        XCTAssertEqual(plan(half)?.transferSize, CGSize(width: 320, height: 180))
        XCTAssertEqual(plan(half, diagonal: 0.1)?.conversion, .transfer)
        XCTAssertEqual(plan(half, .other)?.transferSize, CGSize(width: 640, height: 360))
        XCTAssertEqual(plan(half, .bgra)?.conversion, .bgra)
        XCTAssertNil(plan(full, diagonal: .nan))
        XCTAssertNil(plan(CGSize(width: 2049, height: 1)))
        XCTAssertNil(plan(.zero))
        for (width, height) in [(0, 1), (8193, 1), (1, Int.max), (4097, 4096)] {
            XCTAssertNil(MediaDecodeFramePlan(width: width, height: height, output: full, format: .bgra, a: 1, b: 0, c: 0, d: 1))
        }
    }
}

import Foundation
import LottieFrameStorage
import XCTest

final class WebmFrameLayoutTests: XCTestCase {
    func testScalesWholePointsBeforeRequestingTheAlignedStride() throws {
        let layout = try XCTUnwrap(WebmFrameLayout(size: CGSize(width: 17.75, height: 9.5), backingScale: 2) { width, height in
            XCTAssertEqual(width, 34)
            XCTAssertEqual(height, 18)
            return 192
        })
        XCTAssertEqual(layout.byteCount, 192 * 18)
        let bytes = layout.pixels { width, height, stride in
            XCTAssertEqual([width, height, stride], [34, 18, 192])
            return Data(count: height * stride)
        }
        XCTAssertEqual(bytes?.count, layout.byteCount)
    }

    func testRetainsBGRAAlphaRowOrderAndPadding() throws {
        let layout = try XCTUnwrap(WebmFrameLayout(size: CGSize(width: 2, height: 2), backingScale: 1) { _, _ in 12 })
        let pixels: [UInt8] = [
            1, 2, 3, 255, 0, 0, 0, 0, 0, 0, 0, 0,
            4, 5, 6, 128, 7, 8, 9, 255, 0, 0, 0, 0,
        ]
        XCTAssertEqual(layout.pixels { _, _, _ in Data(pixels) }, pixels)
        XCTAssertNil(layout.pixels { _, _, _ in nil })
        XCTAssertNil(layout.pixels { _, _, _ in Data(pixels.dropLast()) })
        XCTAssertNil(layout.pixels { _, _, _ in Data(pixels + [0]) })
    }

    func testInvalidSizesNeverRequestAStride() {
        for side in [CGFloat.nan, .infinity, .greatestFiniteMagnitude, -1, 0, 0.9, CGFloat(Int.max / 2)] {
            for size in [CGSize(width: side, height: 2), CGSize(width: 2, height: side)] {
                XCTAssertNil(WebmFrameLayout(size: size, backingScale: 3) { _, _ in XCTFail(); return 64 })
            }
        }
        for scale in [0, -1, Int.max] {
            XCTAssertNil(WebmFrameLayout(size: CGSize(width: 2, height: 2), backingScale: scale) { _, _ in XCTFail(); return 64 })
        }
    }

    func testRejectedShortAndOverflowingStridesFailBeforeRendering() {
        for stride: Int? in [nil, 0, 15, Int.max] {
            XCTAssertNil(WebmFrameLayout(size: CGSize(width: 4, height: 2), backingScale: 1) { _, _ in stride })
        }
    }
}

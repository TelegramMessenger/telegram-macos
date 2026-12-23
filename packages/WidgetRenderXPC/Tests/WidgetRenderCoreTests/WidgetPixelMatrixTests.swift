import XCTest
import WidgetPixelMatrix

final class WidgetPixelMatrixTests: XCTestCase {
    func testPaddedRowsAndAlphaUseOriginalPixels() {
        let rotate: [Int16] = [0, 1024, 0, 0, 0, 0, 1024, 0, 1024, 0, 0, 0, 0, 0, 0, 1024]
        var pixels: [UInt8] = [10, 40, 90, 128, 99, 98, 11, 42, 170, 127, 97, 96]
        XCTAssertTrue(WRApplyWidgetPixelMatrix(&pixels, 12, 1, 2, 6, rotate, 16))
        XCTAssertEqual(pixels, [90, 10, 40, 128, 99, 98, 170, 11, 42, 127, 97, 96])
    }

    func testRoundsPositiveHalvesAndClampsSignedProducts() {
        let matrix: [Int16] = [512, -4096, 4096, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1024]
        var pixels: [UInt8] = [129, 2, 1, 73]
        XCTAssertTrue(WRApplyWidgetPixelMatrix(&pixels, 4, 1, 1, 4, matrix, 16))
        XCTAssertEqual(pixels, [65, 0, 255, 73])
    }

    func testRejectsOversizedDimensionsAndEmptyStrideWithoutWriting() {
        let matrix = [Int16](repeating: .max, count: 16)
        let before: [UInt8] = [1, 2, 3, 4]
        var pixels = before
        XCTAssertFalse(WRApplyWidgetPixelMatrix(&pixels, 4, .max, 1, 4, matrix, 16))
        XCTAssertFalse(WRApplyWidgetPixelMatrix(&pixels, 4, 1, .max, 4, matrix, 16))
        XCTAssertFalse(WRApplyWidgetPixelMatrix(&pixels, 4, 1, 1, 0, matrix, 16))
        XCTAssertEqual(pixels, before)
    }

    func testRefusesShortBufferWithoutChangingEitherRow() {
        var pixels: [UInt8] = Array(0..<12)
        let before = pixels
        let matrix = [Int16](repeating: 0, count: 16)
        XCTAssertFalse(WRApplyWidgetPixelMatrix(&pixels, 11, 1, 2, 6, matrix, 16))
        XCTAssertEqual(pixels, before)
    }
}

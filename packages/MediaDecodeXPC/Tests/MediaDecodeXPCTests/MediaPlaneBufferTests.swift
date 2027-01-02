import Foundation
import XCTest
import MediaDecodeValidation

final class MediaPlaneBufferTests: XCTestCase {
    func testReadyPixelsAreKeptAndWrongSizesAreRefused() throws {
        let pixels = [UInt8](1 ... 24)
        XCTAssertEqual(try XCTUnwrap(MediaPlaneBuffer(format: .bgra, width: 3, height: 2, bytes: pixels)).bgra(), pixels)
        for format in [MediaPlaneBuffer.Format.bgra, .videoRange, .fullRange, .videoRangeAlpha] {
            let count = MediaPlaneBuffer.byteCount(format, width: 3, height: 5)
            for wrong in [0, count - 1, count + 1] {
                XCTAssertNil(MediaPlaneBuffer(format: format, width: 3, height: 5, bytes: [UInt8](repeating: 7, count: wrong)))
            }
            XCTAssertNil(MediaPlaneBuffer(format: format, width: 0, height: 5, bytes: []))
            XCTAssertNil(MediaPlaneBuffer(format: format, width: 3, height: 0, bytes: []))
        }
    }
}

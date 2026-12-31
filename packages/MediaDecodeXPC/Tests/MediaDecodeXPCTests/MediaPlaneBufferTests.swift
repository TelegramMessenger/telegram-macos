import Foundation
import XCTest
import MediaDecodeValidation

final class MediaPlaneBufferTests: XCTestCase {
    func testAPictureIsConvertedInItsFormatAndColors() throws {
        let films: [(format: MediaPlaneBuffer.Format, matrix: Int64, primaries: Int64, bytes: [UInt8], premultiplied: Bool, pixel: [UInt8])] = [
            (.videoRange, 1, 1, [120, 100, 170], true, [65, 98, 188, 255]), (.fullRange, 1, 1, [120, 100, 170], true, [70, 100, 179, 255]),
            (.videoRange, 2, 1, [120, 100, 170], true, [62, 105, 196, 255]), (.videoRange, 3, 3, [67, 112, 184], true, [13, 0, 192, 255]),
            (.videoRangeAlpha, 1, 1, [120, 100, 170, 100], true, [25, 38, 74, 100]), (.videoRangeAlpha, 1, 1, [120, 100, 170, 100], false, [166, 250, 255, 100])
        ]
        for film in films {
            let buffer = try XCTUnwrap(MediaPlaneBuffer(format: film.format, width: 1, height: 1, bytes: film.bytes))
            buffer.color = .init(matrix: film.matrix, primaries: film.primaries, transfer: 1)
            XCTAssertEqual(buffer.bgra(premultiplied: film.premultiplied), film.pixel, "\(film)")
        }
    }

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

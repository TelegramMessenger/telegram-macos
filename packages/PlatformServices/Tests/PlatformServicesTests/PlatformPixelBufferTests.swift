import Foundation
import PlatformServices
import XCTest

final class PlatformPixelBufferTests: XCTestCase {
    private let expected: [UInt8] = [10, 20, 30, 40, 50, 60, 70, 80]

    private func pixels(_ bytes: [UInt8], _ format: PlatformPixelFormat, row: Int, height: Int = 1, offset: Int = 0, opaque: Bool = false) -> [UInt8]? {
        let layout = PlatformPixelLayout(width: 2, height: height, bytesPerRow: row, offset: offset, format: format, isOpaque: opaque)
        return PlatformImage(data: Data(bytes), layout: layout)?.pixels.map { [UInt8]($0.premultipliedRGBA) }
    }

    func testEveryIntegerFormatReadsAsRGBA() {
        XCTAssertEqual(pixels(expected, .rgba8, row: 8), expected)
        XCTAssertEqual(pixels([30, 20, 10, 40, 70, 60, 50, 80], .bgra8, row: 8), expected)
        XCTAssertEqual(pixels(expected.flatMap { [0, $0] }, .rgba16, row: 16), expected)
        XCTAssertNil(pixels([UInt8](repeating: 0, count: 16), .rgba16Float, row: 16))
    }

    func testPaddingOffsetSlicesAndOpaquePixels() {
        XCTAssertEqual(pixels([9, 9] + expected + [7, 7] + expected + [7, 7], .rgba8, row: 10, height: 2, offset: 2), expected + expected)
        XCTAssertEqual(pixels(expected, .rgba8, row: 8, opaque: true), [10, 20, 30, 255, 50, 60, 70, 255])
        let slice = Data([1, 2, 3] + expected).dropFirst(3)
        XCTAssertEqual(PlatformImage(data: slice, layout: PlatformPixelLayout(width: 2, height: 1, bytesPerRow: 8, format: .rgba8))?.pixels?.premultipliedRGBA, Data(expected))
    }

    func testLayoutsThatDoNotFitTheBytesAreRejected() {
        XCTAssertNil(pixels(expected, .rgba8, row: 7))
        XCTAssertNil(pixels(expected, .rgba8, row: 8, height: 2))
        XCTAssertNil(pixels(expected, .rgba8, row: 8, offset: 1))
        XCTAssertNil(pixels(expected, .rgba8, row: 8, offset: -1))
        XCTAssertNil(pixels(expected, .rgba8, row: 8, height: 0))
        XCTAssertNil(pixels(expected, .rgba8, row: .max, height: 2))
        XCTAssertNil(PlatformPixelLayout(width: .max, height: 1, bytesPerRow: .max, format: .bgra8).byteCount)
    }
}

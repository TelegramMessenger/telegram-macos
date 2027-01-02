import Foundation
import ImageDecodeValidation
import XCTest

final class ImageDecodeFileHeaderTests: XCTestCase {
    func testBridgeZeroesOffsetsAndTrimsEnd() throws {
        let canvas: [UInt8] = [10, 0, 0, 0, 8, 0, 0, 0, 63, 0, 0, 31, 0, 0]
        let chunks = Data("ALPH".utf8) + [1, 0, 0, 0, 9, 0] + Data("EXIF".utf8) + [2, 0, 0, 0, 0x49, 0x49]
        let webP = Data("RIFF".utf8) + [UInt8(8 + canvas.count + chunks.count), 0, 0, 0] + Data("WEBPVP8X".utf8) + canvas + chunks
        var bytes = [UInt8](webP + Data(count: 3))
        try XCTUnwrap(ImageDecodeFileHeader(Data(bytes))).hideBlocks(in: &bytes, exceptFirstEXIF: false)
        XCTAssertEqual(bytes.count, webP.count)
        XCTAssertEqual(bytes[webP.count - 2], 0)
    }
}

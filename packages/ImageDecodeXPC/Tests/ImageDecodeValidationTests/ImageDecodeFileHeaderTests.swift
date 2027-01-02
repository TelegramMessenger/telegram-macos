import Foundation
import ImageDecodeValidation
import XCTest

final class ImageDecodeFileHeaderTests: XCTestCase {
    private static let turnedPNG = "iVBORw0KGgoAAAANSUhEUgAAAEAAAAAgCAIAAAAt/+nTAAAAGmVYSWZJSSoACAAAAAEAEgEDAAEAAAAIAAAAAAAAAKLCAxsAAABBSURBVHja7dfBDQAwCAOx0P13plOgUsm3APIvVGe2Gj5w8nkAAAAAAAAAAAAA76pkdrC3fwAAAAAAAAAAAABgaxcgkgU7L48T3wAAAABJRU5ErkJggg=="

    private func jpeg(before: [UInt8]) -> Data {
        Data([0xff, 0xd8] + before + validationJPEGSegment(0xc0, [8, 1, 0, 2, 0, 1, 0, 0x11, 0]) + validationJPEGSegment(0xda, [1, 0, 0]))
    }

    private func exif(_ value: UInt8) -> [UInt8] {
        validationJPEGSegment(0xe1, Array("Exif".utf8) + [0, 0, 0x4d, 0x4d, 0, 42, 0, 0, 0, 8, 0, 2, 1, 0x0f, 0, 2, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0x12, 0, 3, 0, 0, 0, 1, 0, value, 0, 0])
    }

    private func webP(canvas: [UInt8], _ chunks: Data) -> Data {
        Data("RIFF".utf8) + [UInt8(8 + canvas.count + chunks.count), 0, 0, 0] + Data("WEBPVP8X".utf8) + canvas + chunks
    }

    func testHidesBlocks() throws {
        func hidden(_ data: Data, exceptFirst: Bool = false) throws -> [Int] {
            var bytes = [UInt8](data)
            try XCTUnwrap(ImageDecodeFileHeader(data)).hideBlocks(in: &bytes, exceptFirstEXIF: exceptFirst)
            let changed = zip(data, bytes).enumerated().filter { $1.0 != $1.1 }.map(\.offset)
            XCTAssertTrue(changed.allSatisfy { bytes[$0] == 0 })
            return changed
        }
        let other = validationJPEGSegment(0xe1, Array("http://ns".utf8)), two = jpeg(before: other + exif(6) + exif(3)), first = 2 + other.count + 4
        XCTAssertEqual(try hidden(two), [first, first + exif(6).count])
        XCTAssertEqual(try hidden(([0, 0] + two).dropFirst(2)), [first, first + exif(6).count])
        XCTAssertEqual(try hidden(two, exceptFirst: true), [first + exif(6).count])
        XCTAssertEqual(try hidden(jpeg(before: other)), [])
        let png = try XCTUnwrap(Data(base64Encoded: Self.turnedPNG)), start = try XCTUnwrap(png.range(of: Data("eXIf".utf8))).upperBound
        XCTAssertEqual(try hidden(png), [start])
        let empty = png.prefix(33) + [0, 0, 0, 0] + Data("eXIf".utf8) + [0, 0, 0, 0] + png.dropFirst(33)
        XCTAssertEqual(try hidden(empty), [start + 12])
        for extra in [0, 1, 2] as [UInt8] {
            let canvas = [10 + extra, 0, 0, 0, 8, 0, 0, 0, 63, 0, 0, 31, 0, 0] + [UInt8](repeating: 0, count: Int(extra + extra % 2))
            let webP = webP(canvas: canvas, Data("ALPH".utf8) + [1, 0, 0, 0, 9, 0] + Data("EXIF".utf8) + [2, 0, 0, 0, 0x49, 0x49])
            XCTAssertEqual(try hidden(webP), [webP.count - 2])
            for after in [Data(count: 3), Data(count: 40), Data("EXIF".utf8) + [2, 0, 0, 0, 0x49, 0x49], Data("EXIF".utf8) + [0, 0, 0, 0x30, 0x49, 0x49]] {
                var bytes = [UInt8](webP + after)
                try XCTUnwrap(ImageDecodeFileHeader(webP + after)).hideBlocks(in: &bytes, exceptFirstEXIF: true)
                XCTAssertEqual(bytes, [UInt8](webP))
            }
        }
        for (length, offsets) in [(4096, []), (4097, [41])] {
            let profile = png.prefix(33) + [0, 0, UInt8(length >> 8), UInt8(length & 0xff)] + Data("iCCP".utf8) + Data(repeating: 0x78, count: length + 4) + png.dropFirst(33)
            XCTAssertEqual(try hidden(profile, exceptFirst: true), offsets)
        }
    }
}

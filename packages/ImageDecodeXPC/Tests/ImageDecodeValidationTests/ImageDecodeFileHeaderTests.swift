import Foundation
import ImageDecodeValidation
import XCTest

final class ImageDecodeFileHeaderTests: XCTestCase {
    private static let turnedPNG = "iVBORw0KGgoAAAANSUhEUgAAAEAAAAAgCAIAAAAt/+nTAAAAGmVYSWZJSSoACAAAAAEAEgEDAAEAAAAIAAAAAAAAAKLCAxsAAABBSURBVHja7dfBDQAwCAOx0P13plOgUsm3APIvVGe2Gj5w8nkAAAAAAAAAAAAA76pkdrC3fwAAAAAAAAAAAABgaxcgkgU7L48T3wAAAABJRU5ErkJggg=="
    private static let losslessWebP = "UklGRjgAAABXRUJQVlA4TCwAAAAvP8AHEB8gEEjeHzqN+RcQFPwf3QBGZA+ASIDEk570pIlMjej/BAyLvoJHXw=="
    private static let animatedWebP = "UklGRkIBAABXRUJQVlA4WAoAAAACAAAAPwAAHwAAQU5J"
    private static let lossyWebP = "UklGRoAAAABXRUJQVlA4IHQAAAAwBgCdASpAACAAPi0Q"

    private func header(_ base64: String) throws -> ImageDecodeFileHeader? { ImageDecodeFileHeader(try XCTUnwrap(Data(base64Encoded: base64))) }

    private func segment(_ marker: UInt8, _ bytes: [UInt8]) -> [UInt8] { [0xff, marker, 0, UInt8(bytes.count + 2)] + bytes }

    private func jpeg(frame marker: UInt8 = 0xc0, before: [UInt8] = []) -> Data {
        Data([0xff, 0xd8] + before + segment(marker, [8, 1, 0, 2, 0, 1, 0, 0x11, 0]) + segment(0xda, [1, 0, 0]))
    }

    private func exif(_ value: UInt8, type: UInt8 = 3, offset: UInt8 = 8, count: UInt8 = 1) -> [UInt8] {
        segment(0xe1, Array("Exif".utf8) + [0, 0, 0x4d, 0x4d, 0, 42, 0, 0, 0, offset, 0, 2, 1, 0x0f, 0, 2, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0x12, 0, type, 0, 0, 0, count, 0, value, 0, 0])
    }

    func testReadsJPEG() throws {
        let plain = try XCTUnwrap(ImageDecodeFileHeader(jpeg()))
        XCTAssertEqual([plain.width, plain.height, plain.orientation], [512, 256, 1])
        XCTAssertEqual([plain.hasAlpha, plain.isAnimated], [false, false])
        XCTAssertNotNil(ImageDecodeFileHeader(jpeg(frame: 0xc2)))
        for value in 1 ... 8 as ClosedRange<UInt8> { XCTAssertEqual(ImageDecodeFileHeader(jpeg(before: exif(value)))?.orientation, Int(value)) }
        for segment in [exif(0), exif(9), exif(6, type: 4), exif(6, count: 2), exif(6, offset: 7), exif(6, offset: 200), exif(3) + exif(6), segment(0xe1, Array("http://ns".utf8)) + exif(3)] {
            XCTAssertEqual(ImageDecodeFileHeader(jpeg(before: segment))?.orientation, segment.starts(with: exif(3)) || segment[4] == 0x68 ? 3 : 1)
        }
    }

    private func webP(canvas: [UInt8] = [10, 0, 0, 0, 8, 0, 0, 0, 63, 0, 0, 31, 0, 0], _ chunks: Data) -> Data {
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
        let other = segment(0xe1, Array("http://ns".utf8)), two = jpeg(before: other + exif(6) + exif(3)), first = 2 + other.count + 4
        XCTAssertEqual(try hidden(two), [first, first + exif(6).count])
        XCTAssertEqual(try hidden(([0, 0] + two).dropFirst(2)), [first, first + exif(6).count])
        XCTAssertEqual(try hidden(two, exceptFirst: true), [first + exif(6).count])
        XCTAssertEqual(try hidden(jpeg(before: other)), [])
        let png = try XCTUnwrap(Data(base64Encoded: Self.turnedPNG)), start = try XCTUnwrap(png.range(of: Data("eXIf".utf8))).upperBound
        XCTAssertEqual(try hidden(png), [start])
        let empty = png.prefix(33) + [0, 0, 0, 0] + Data("eXIf".utf8) + [0, 0, 0, 0] + png.dropFirst(33)
        XCTAssertEqual(ImageDecodeFileHeader(empty)?.orientation, 1)
        XCTAssertEqual(try hidden(empty), [start + 12])
        for extra in [0, 1, 2] as [UInt8] {
            let canvas = [10 + extra, 0, 0, 0, 8, 0, 0, 0, 63, 0, 0, 31, 0, 0] + [UInt8](repeating: 0, count: Int(extra + extra % 2))
            let webP = webP(canvas: canvas, Data("ALPH".utf8) + [1, 0, 0, 0, 9, 0] + Data("EXIF".utf8) + [2, 0, 0, 0, 0x49, 0x49])
            XCTAssertEqual(try hidden(webP), [webP.count - 2])
            XCTAssertNil(ImageDecodeFileHeader(webP.dropLast()))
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

    func testReadsAnimations() throws {
        for version in ["GIF87a", "GIF89a"] {
            let gif = try XCTUnwrap(ImageDecodeFileHeader(Data(version.utf8) + [64, 1, 240, 0]))
            XCTAssertEqual([gif.width, gif.height], [320, 240])
            XCTAssertEqual([gif.kind == .gif, gif.isAnimated], [true, true])
            XCTAssertNil(ImageDecodeFileHeader(Data(version.utf8) + [64, 1, 240]))
        }
        XCTAssertNil(ImageDecodeFileHeader(Data("GIF88a".utf8) + [64, 1, 240, 0]))
        func film(_ milliseconds: [Int]) -> ImageDecodeFileHeader? {
            let frames = milliseconds.map { Data("ANMF".utf8) + [16, 0, 0, 0] + Data(count: 12) + [UInt8($0 & 255), UInt8($0 >> 8), 0, 0] }.joined(), count = 22 + frames.count
            return ImageDecodeFileHeader(Data("RIFF".utf8) + [UInt8(count & 255), UInt8(count >> 8 & 255), UInt8(count >> 16), 0] + Data("WEBPVP8X".utf8) + [10, 0, 0, 0, 2, 0, 0, 0, 63, 0, 0, 31, 0, 0] + frames)
        }
        let webP = try XCTUnwrap(film([40, 1, 1000]))
        XCTAssertEqual(webP.frameDurations, [0.04, 0.001, 1])
        XCTAssertEqual([webP.isAnimated, webP.largestFrameBytes == 16], [true, true])
        XCTAssertEqual(film(Array(repeating: 40, count: 4096))?.frameDurations.count, 4096)
        XCTAssertNil(film(Array(repeating: 40, count: 4097)))
    }

    func testRejectsWebPWhoseCanvasAndPictureDifferInSize() throws {
        func picture(_ width: UInt8, _ height: UInt8, length: UInt8 = 10) -> Data { Data("VP8 ".utf8) + [length, 0, 0, 0, 0x30, 0, 0, 0x9d, 1, 0x2a, width, 0, height, 0] }
        XCTAssertEqual(ImageDecodeFileHeader(webP(picture(64, 32)))?.isAnimated, false)
        for chunks in [picture(65, 32), picture(64, 33), picture(64, 32) + picture(16, 16), picture(64, 32, length: 9), picture(64, 32, length: 11), picture(65, 32, length: 200)] {
            XCTAssertNil(ImageDecodeFileHeader(webP(chunks)))
        }
        XCTAssertEqual(ImageDecodeFileHeader(webP(picture(64, 32) + Data("ANMF".utf8) + [0, 0, 0, 0]))?.isAnimated, true)
        func lossless(_ width: Int, _ height: Int, length: UInt8 = 5, signature: UInt8 = 0x2f) -> Data {
            let bits = UInt32(width - 1) | UInt32(height - 1) << 14
            let header = (0 ..< 4).map { UInt8(truncatingIfNeeded: bits >> ($0 * 8)) }
            return Data("VP8L".utf8) + [length, 0, 0, 0, signature] + header
        }
        XCTAssertEqual(ImageDecodeFileHeader(webP(lossless(64, 32)))?.isAnimated, false)
        for chunks in [lossless(65, 32), lossless(64, 33), lossless(16384, 16384), lossless(64, 32) + lossless(16, 16), lossless(64, 32, length: 4), lossless(64, 32, signature: 0x2e)] {
            XCTAssertNil(ImageDecodeFileHeader(webP(chunks)))
        }
    }

    func testRejectsJPEGWithoutOneUsableFrame() {
        for marker in [0xc3, 0xc5, 0xc9, 0xcd, 0xcf] as [UInt8] { XCTAssertNil(ImageDecodeFileHeader(jpeg(frame: marker))) }
        XCTAssertNil(ImageDecodeFileHeader(jpeg(before: segment(0xc0, [8, 1, 0, 1, 0, 1, 0, 0x11, 0]))))
        for marker in [0x01, 0xd0, 0xd7, 0xd8, 0xd9] as [UInt8] { XCTAssertNil(ImageDecodeFileHeader(jpeg(before: [0xff, marker]))) }
        XCTAssertNil(ImageDecodeFileHeader(jpeg(before: [0xff, 0xe0, 0, 1])))
        XCTAssertNil(ImageDecodeFileHeader(jpeg(before: [0xff, 0xe0, 0xff, 0xff])))
    }

    func testReadsPNGAndWebP() throws {
        let png = try XCTUnwrap(header(Self.turnedPNG))
        XCTAssertEqual([png.width, png.height, png.orientation], [64, 32, 8])
        XCTAssertFalse(png.hasAlpha)
        for (base64, hasAlpha, isAnimated) in [(Self.losslessWebP, true, false), (Self.lossyWebP, false, false), (Self.animatedWebP, false, true)] {
            let webP = try XCTUnwrap(header(base64))
            XCTAssertEqual([webP.width, webP.height, webP.orientation], [64, 32, 1])
            XCTAssertEqual([webP.hasAlpha, webP.isAnimated], [hasAlpha, isAnimated])
        }
    }

    func testRejectsEveryTruncatedHeaderAndOtherData() throws {
        let jpeg = jpeg(before: exif(6)), png = try XCTUnwrap(Data(base64Encoded: Self.turnedPNG)), pixels = try XCTUnwrap(png.range(of: Data("IDAT".utf8)))
        let lossy = try XCTUnwrap(Data(base64Encoded: Self.lossyWebP)), lossless = try XCTUnwrap(Data(base64Encoded: Self.losslessWebP))
        for (data, end) in [(jpeg, jpeg.count - 5), (png, pixels.upperBound), (lossy, 30), (lossless, 25)] {
            for length in 0 ..< end { XCTAssertNil(ImageDecodeFileHeader(data.prefix(length)), "\(length) of \(end)") }
            XCTAssertEqual(ImageDecodeFileHeader(data.prefix(end)), ImageDecodeFileHeader(data))
            XCTAssertNotNil(ImageDecodeFileHeader(([0, 0] + data).dropFirst(2)))
        }
        for (width, height) in [(10000, 10000), (10001, 10000), (65537, 1), (0, 32), (.max, .max)] as [(UInt32, UInt32)] {
            let sides = Data([width, height].flatMap { side in [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: side >> $0) } })
            XCTAssertEqual(ImageDecodeFileHeader(png.prefix(16) + sides + png.dropFirst(24)) != nil, width == 10000)
        }
        let video = Data("ftyp".utf8), long = Data([0xff, 0xd8, 0xff, 0xe0]) + video + Data(count: 0x6670) + jpeg.dropFirst(2)
        for data in [lossy.prefix(4) + video + lossy.dropFirst(8), long] { XCTAssertNil(ImageDecodeFileHeader(data)) }
        for text in ["", "GIF89a", "%PDF-1.7", "RIFF\0\0\0\0WAVEfmt ", "RIFF\0\0\0\0WEBPALPH\0\0\0\0"] { XCTAssertNil(ImageDecodeFileHeader(Data(text.utf8))) }
    }
}

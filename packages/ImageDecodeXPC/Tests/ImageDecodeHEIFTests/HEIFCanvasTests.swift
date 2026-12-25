import Foundation
import ImageDecodeHEIF
import XCTest

final class HEIFCanvasTests: XCTestCase {
    private func planes(_ level: Int, _ blue: Int = 128, _ red: Int = 128, width: Int, height: Int, matrix: Int = 6, isFullRange: Bool = true) -> HEIFPlanes? {
        let half = (width + 1) / 2, lines = (height + 1) / 2
        return HEIFPlanes(width: width, height: height, chromaWidth: half, chromaHeight: lines, luma: [UInt8](repeating: UInt8(level), count: width * height),
                          blue: [UInt8](repeating: UInt8(blue), count: half * lines), red: [UInt8](repeating: UInt8(red), count: half * lines), matrix: matrix, isFullRange: isFullRange)
    }

    private func numbered(columns: Int, rows: Int, width: Int, height: Int, side: Int) -> HEIFWriter {
        var writer = HEIFWriter.tiles(columns: columns, rows: rows, width: width, height: height, side: side)
        for index in 0 ..< columns * rows { writer.items[index].data = [UInt8(10 * (index + 1))] }
        return writer
    }

    private func levels(_ pixels: [UInt8]) -> [Int] {
        stride(from: 0, to: pixels.count, by: 4).map { Int(pixels[$0]) }
    }

    private func drawn(_ picture: HEIFPicture, width: Int, height: Int, isTurned: Bool = false, side: Int = 4) -> [UInt8]? {
        picture.premultipliedBGRA(width: width, height: height, isTurned: isTurned, isCancelled: { false }) { planes(Int($0.data[0]), width: side, height: side) }
    }

    func testTilesAreJoinedRowByRowAndCutToThePicture() throws {
        let picture = try XCTUnwrap(HEIFPicture(numbered(columns: 2, rows: 2, width: 6, height: 5, side: 4).written()))
        let pixels = try XCTUnwrap(drawn(picture, width: 6, height: 5))
        XCTAssertEqual(levels(pixels), [10, 10, 10, 10, 20, 20] + [10, 10, 10, 10, 20, 20] + [10, 10, 10, 10, 20, 20] + [10, 10, 10, 10, 20, 20] + [30, 30, 30, 30, 40, 40])
        XCTAssertEqual(pixels.count, 6 * 5 * 4)
        XCTAssertEqual(Array(pixels.prefix(4)), [10, 10, 10, 255])
    }

    func testPlanesLargerThanTheCellAreRefused() throws {
        let picture = try XCTUnwrap(HEIFPicture(numbered(columns: 2, rows: 1, width: 8, height: 4, side: 4).written()))
        XCTAssertNotNil(drawn(picture, width: 8, height: 4, side: 4))
        XCTAssertNil(drawn(picture, width: 8, height: 4, side: 6))
        XCTAssertNil(picture.premultipliedBGRA(width: 8, height: 4, isTurned: false, isCancelled: { false }) { _ in planes(1, width: 4, height: 6) })
    }

    func testTheReservationCoversARowOfCellsAndOneAlignedFrame() throws {
        var writer = HEIFWriter.tiles(columns: 4, rows: 256, width: 4096, height: 256)
        writer.properties[0] = HEIFWriter.size(1024, 1)
        let picture = try XCTUnwrap(HEIFPicture(writer.written()))
        XCTAssertGreaterThanOrEqual(picture.decodingBytes, 4 * 1024 * 1 * 3 + 1024 * 64 * 12)
    }

    func testTheCutComesBeforeTheTurnAndTheTurnOnlyWhenAsked() throws {
        var writer = numbered(columns: 2, rows: 1, width: 8, height: 4, side: 4)
        writer.properties += [HEIFWriter.aperture(4, 2), ("irot", [3])]
        writer.items[2].properties += [4, 5]
        let picture = try XCTUnwrap(HEIFPicture(writer.written()))
        XCTAssertEqual([picture.width, picture.height, picture.orientation], [4, 2, 6])
        XCTAssertEqual(levels(try XCTUnwrap(drawn(picture, width: 4, height: 2))), [10, 10, 20, 20, 10, 10, 20, 20])
        XCTAssertEqual(levels(try XCTUnwrap(drawn(picture, width: 4, height: 2, isTurned: true))), [10, 10, 10, 10, 20, 20, 20, 20])
    }

    func testAReducedPictureAveragesThePixelsUnderIt() throws {
        let picture = try XCTUnwrap(HEIFPicture(numbered(columns: 2, rows: 2, width: 8, height: 8, side: 4).written()))
        XCTAssertEqual(levels(try XCTUnwrap(drawn(picture, width: 2, height: 2))), [10, 20, 30, 40])
        XCTAssertEqual(levels(try XCTUnwrap(drawn(picture, width: 1, height: 1))), [25])
        XCTAssertNil(drawn(picture, width: 9, height: 8))
        XCTAssertNil(drawn(picture, width: 0, height: 1))
    }

    func testTheMatrixAndRangeOfThePictureGiveItsColours() throws {
        let picture = try XCTUnwrap(HEIFPicture(HEIFWriter.single(width: 2, height: 2).written()))
        func color(_ level: Int, _ blue: Int, _ red: Int, matrix: Int, isFullRange: Bool) -> [Int]? {
            picture.premultipliedBGRA(width: 1, height: 1, isTurned: false, isCancelled: { false }) { _ in
                planes(level, blue, red, width: 2, height: 2, matrix: matrix, isFullRange: isFullRange)
            }.map { [Int($0[2]), Int($0[1]), Int($0[0]), Int($0[3])] }
        }
        XCTAssertEqual(color(76, 85, 255, matrix: 6, isFullRange: true), [254, 0, 0, 255])
        XCTAssertEqual(color(81, 90, 240, matrix: 6, isFullRange: false), [254, 0, 0, 255])
        XCTAssertEqual(color(63, 102, 240, matrix: 1, isFullRange: false), [255, 1, 0, 255])
        XCTAssertEqual(color(235, 128, 128, matrix: 1, isFullRange: false), [255, 255, 255, 255])
        XCTAssertEqual(color(16, 128, 128, matrix: 1, isFullRange: false), [0, 0, 0, 255])
        XCTAssertEqual(color(20, 30, 40, matrix: 0, isFullRange: true), [40, 20, 30, 255])
    }

    func testTheColorPropertyOfTheFileOutranksTheStreamAndNamesTheSpace() throws {
        func written(_ color: [UInt8]) throws -> HEIFPicture {
            var writer = HEIFWriter.single(width: 2, height: 2)
            writer.properties.append(("colr", color))
            writer.items[0].properties.append(3)
            return try XCTUnwrap(HEIFPicture(writer.written()))
        }
        let wide = try written(Array("nclx".utf8) + [0, 12, 0, 13, 0, 1, 0])
        XCTAssertEqual(wide.colorSpace, .displayP3)
        func pixel(_ picture: HEIFPicture, _ level: Int, _ blue: Int, _ red: Int) -> [Int]? {
            picture.premultipliedBGRA(width: 1, height: 1, isTurned: false, isCancelled: { false }) { _ in planes(level, blue, red, width: 2, height: 2, matrix: 6, isFullRange: true) }
                .map { [Int($0[2]), Int($0[1]), Int($0[0])] }
        }
        let standard = try written(Array("nclx".utf8) + [0, 1, 0, 13, 0, 6, 0x80]), narrow = try written(Array("nclx".utf8) + [0, 12, 0, 13, 0, 6, 0x80])
        XCTAssertEqual(pixel(standard, 180, 100, 170), [239, 160, 130])
        let matched = try XCTUnwrap(pixel(narrow, 180, 100, 170))
        XCTAssertTrue(zip(matched, [253, 155, 124]).allSatisfy { abs($0 - $1) <= 1 }, "\(matched)")
        XCTAssertEqual(pixel(wide, 63, 102, 240), [255, 0, 0])
        XCTAssertEqual(try written(Array("nclx".utf8) + [0, 1, 0, 13, 0, 6, 0x80]).colorSpace, .sRGB)
        XCTAssertEqual(try written(Array("prof".utf8) + [1, 2, 3]).colorSpace, .profile(Data([1, 2, 3])))
    }

    func testHalvedColourSamplesSitOnTheEvenRowsAndColumns() throws {
        let picture = try XCTUnwrap(HEIFPicture(HEIFWriter.single(width: 4, height: 4).written()))
        let planes = HEIFPlanes(width: 4, height: 4, chromaWidth: 2, chromaHeight: 2, luma: [UInt8](repeating: 0, count: 16), blue: [0, 100, 200, 60], red: [0, 0, 0, 0], matrix: 0, isFullRange: true)
        let drawn = try XCTUnwrap(picture.premultipliedBGRA(width: 4, height: 4, isTurned: false, isCancelled: { false }) { _ in planes })
        XCTAssertEqual(stride(from: 0, to: 64, by: 4).map { Int(drawn[$0]) }, [0, 50, 100, 100, 100, 90, 80, 80, 200, 130, 60, 60, 200, 130, 60, 60])
    }

    func testTheAlphaPictureMultipliesTheColours() throws {
        var writer = HEIFWriter.single(width: 2, height: 2)
        writer.properties.append(HEIFWriter.auxiliary("urn:mpeg:hevc:2015:auxid:1"))
        writer.items[0].data = [200]
        writer.items.append(HEIFWriter.Item(data: [51], properties: [1, 2, 3]))
        writer.references = [("auxl", 2, [1])]
        let picture = try XCTUnwrap(HEIFPicture(writer.written()))
        XCTAssertEqual(drawn(picture, width: 2, height: 2, side: 2).map { Array($0.prefix(4)) }, [40, 40, 40, 51])
    }

    func testAFailedTileAPictureTooSmallAndACancelledRequestGiveNothing() throws {
        let picture = try XCTUnwrap(HEIFPicture(numbered(columns: 2, rows: 2, width: 8, height: 8, side: 4).written()))
        XCTAssertNil(picture.premultipliedBGRA(width: 8, height: 8, isTurned: false, isCancelled: { false }) { $0.data[0] == 30 ? nil : planes(1, width: 4, height: 4) })
        XCTAssertNil(drawn(picture, width: 8, height: 8, side: 2))
        var calls = 0
        XCTAssertNil(picture.premultipliedBGRA(width: 8, height: 8, isTurned: false, isCancelled: { calls > 0 }) { _ in
            calls += 1
            return planes(1, width: 4, height: 4)
        })
        XCTAssertEqual(calls, 1)
        XCTAssertNil(HEIFPlanes(width: 4, height: 4, chromaWidth: 3, chromaHeight: 2, luma: [UInt8](repeating: 0, count: 16), blue: [0], red: [0], matrix: 6, isFullRange: true))
        XCTAssertNil(HEIFPlanes(width: 4, height: 4, chromaWidth: 0, chromaHeight: 0, luma: [0], blue: [], red: [], matrix: 6, isFullRange: true))
    }
}

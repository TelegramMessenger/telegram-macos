import Foundation
import ImageDecodeTIFF
import XCTest

final class PhotoshopPictureTests: XCTestCase {
    private static let red: [UInt8] = [0, 40, 128, 255, 200, 100, 60, 20], green: [UInt8] = [255, 200, 128, 0, 30, 90, 150, 210], blue: [UInt8] = [10, 250, 128, 60, 70, 130, 190, 240]
    private static let planes = [red, green, blue]
    private static let colors: [[UInt8]] = [[0, 255, 10], [40, 200, 250], [128, 128, 128], [255, 0, 60], [200, 30, 70], [100, 90, 130], [60, 150, 190], [20, 210, 240]]

    private func pixels(_ file: [UInt8], width: Int? = nil, height: Int? = nil, isTurned: Bool = false) -> [[UInt8]]? {
        guard let picture = PhotoshopPicture(file) else { return nil }
        return picture.premultipliedBGRA(width: width ?? picture.width, height: height ?? picture.height, isTurned: isTurned, isCancelled: { false }).map { bytes in
            stride(from: 0, to: bytes.count, by: 4).map { [bytes[$0 + 2], bytes[$0 + 1], bytes[$0], bytes[$0 + 3]] }
        }
    }

    private static let zipWithExtraChannel = "OEJQUwABAAAAAAAAAAQAAAACAAAABAAIAAMAAAAAAAAAAAAAAAAAA3icY9CIqD8x58aN/yd3NMjZ2NhwfWjb42ZjY8Twv7H+hDljAwD8lQ6R"

    func testZIPCompositesFromPSDTools() throws {
        let files = [
            "OEJQUwABAAAAAAAAAAMAAAACAAAABAAIAAMAAAAAAAAAAAAAAAAAAnicY9Bo+H8ixUbk/4kGBrmoaZe4fjXYuDXt+wAAhbsLgQ==",
            "OEJQUwABAAAAAAAAAAMAAAACAAAABAAIAAMAAAAAAAAAAAAAAAAAA3icY9CIqD8x58aN/yd3NMjZ2NhwfWjb42ZjYwQAk0QLEg==",
            "OEJQUwABAAAAAAAAAAMAAAACAAAABAAQAAMAAAAAAAAAAAAAAAAAA3icY2DQ0IiIqK8/cWL2nOs3rt/4///Eye076hvk5GzAgIvrw4fWtt173NxAPCMjAEEXFhs=",
            "OEJQUwABAAAAAAAAAAMAAAACAAAABAAgAAMAAAAAAAAAAAAAAAAAA3icY7BjZDio8KChYcGDBoaFD+rt/zP8525YYaDBoLFBE4jtGRgONpzYwcBwYkcDw8kd9baMjAwbjyTZzDvyyEYeiG2ZGP4/imorMADijUAMNI7Bt8zGSOabjdFcIAYAU3kmVw==",
            Self.zipWithExtraChannel
        ]
        let raw = PhotoshopWriter(planes: Self.planes).file
        for encoded in files {
            let file = Array(try XCTUnwrap(Data(base64Encoded: encoded)))
            let picture = try XCTUnwrap(PhotoshopPicture(file))
            XCTAssertFalse(picture.hasAlpha)
            XCTAssertEqual(pixels(file), Self.colors.map { $0 + [255] })
            XCTAssertEqual(pixels(file, width: 2, height: 1), pixels(raw, width: 2, height: 1))
            XCTAssertNil(picture.premultipliedBGRA(width: 4, height: 2, isTurned: false, isCancelled: { true }))
        }
    }

    func testZIPTransparencyUsesTheMergedAlphaChannel() throws {
        let zip = try XCTUnwrap(Data(base64Encoded: Self.zipWithExtraChannel))
        let planes = Self.planes + [[0, 255, 128, 255, 200, 255, 0, 128]]
        let raw = PhotoshopWriter(planes: planes, layers: PhotoshopWriter.layers(-1)).file
        let file = Array(raw.dropLast(2 + planes.count * 8)) + zip.dropFirst(38)
        let picture = try XCTUnwrap(PhotoshopPicture(file))
        XCTAssertTrue(picture.hasAlpha)
        XCTAssertGreaterThanOrEqual(picture.bufferBytes, try XCTUnwrap(PhotoshopPicture(raw)).bufferBytes + 3 * planes.count * 8)
        XCTAssertEqual(pixels(file), pixels(raw))
    }

    func testZIPRequiresOneCompleteStreamForAllPlanes() throws {
        let file = Array(try XCTUnwrap(Data(base64Encoded: Self.zipWithExtraChannel)))
        for end in 40 ..< file.count { XCTAssertNil(pixels(Array(file.prefix(end)))) }
        XCTAssertNil(pixels(file + [0]))
        for (index, value) in [(13, 3), (13, 5), (39, 4), (40, 0), (file.count - 1, 0)] {
            var broken = file
            broken[index] = UInt8(value)
            XCTAssertNil(pixels(broken))
        }
        var large = file
        large[14 ..< 22] = ArraySlice(PhotoshopWriter.number(10000, 4) + PhotoshopWriter.number(10000, 4))
        XCTAssertNil(PhotoshopPicture(large))
    }

    func testTurnSizeAndDamageReachTheReader() throws {
        let turn: [UInt8] = [0x4d, 0x4d, 0, 42, 0, 0, 0, 8, 0, 1, 1, 0x12, 0, 3, 0, 0, 0, 1, 0, 6, 0, 0, 0, 0, 0, 0]
        let file = PhotoshopWriter(planes: Self.planes, resources: [(1058, turn)]).file, picture = try XCTUnwrap(PhotoshopPicture(file))
        XCTAssertEqual([picture.width, picture.height, picture.orientation], [4, 2, 6])
        XCTAssertEqual(pixels(file, isTurned: true), [4, 0, 5, 1, 6, 2, 7, 3].map { Self.colors[$0] + [255] })
        XCTAssertNil(pixels(file, width: 5))
        XCTAssertNil(PhotoshopPicture(Array(file.dropLast())))
        XCTAssertNil(PhotoshopPicture(Array(file.prefix(14)) + [0x7f, 0xff, 0xff, 0xff] + file.dropFirst(18)))
    }
}

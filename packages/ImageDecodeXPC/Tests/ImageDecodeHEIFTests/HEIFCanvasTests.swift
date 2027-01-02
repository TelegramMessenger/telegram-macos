import Foundation
import ImageDecodeHEIF
import XCTest

final class HEIFCanvasTests: XCTestCase {
    private func sample(_ name: String, _ changes: [(String, [UInt8])] = []) throws -> [UInt8] {
        var bytes = [UInt8](try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Samples/" + name)))
        for (kind, body) in changes {
            let at = try XCTUnwrap(Data(bytes).range(of: Data(kind.utf8)), kind).upperBound
            bytes.replaceSubrange(at ..< at + body.count, with: body)
        }
        return bytes
    }

    private func planes(_ tile: HEIFTile, _ level: UInt8, _ blue: UInt8 = 128, _ red: UInt8 = 128, matrix: Int = 6, isFullRange: Bool = true) -> HEIFPlanes? {
        let half = (tile.width + 1) / 2, lines = (tile.height + 1) / 2
        return HEIFPlanes(width: tile.width, height: tile.height, chromaWidth: half, chromaHeight: lines, luma: [UInt8](repeating: level, count: tile.width * tile.height),
                          blue: [UInt8](repeating: blue, count: half * lines), red: [UInt8](repeating: red, count: half * lines), matrix: matrix, isFullRange: isFullRange)
    }

    private func pixel(_ picture: HEIFPicture, decode: (HEIFTile) -> HEIFPlanes?) -> [Int]? {
        picture.premultipliedBGRA(width: 1, height: 1, isTurned: false, isCancelled: { false }, decode: decode).map { [Int($0[2]), Int($0[1]), Int($0[0]), Int($0[3])] }
    }

    func testEveryTileArrivesInOrderWithItsSettingsAndData() throws {
        for (name, settings, count) in [("plain.avif", "av1C", 1), ("p3-turned.heic", "hvcC", 1), ("mp12.heic", "hvcC", 48)] {
            let bytes = try sample(name), picture = try XCTUnwrap(HEIFPicture(bytes))
            var tiles: [HEIFTile] = []
            let drawn = try XCTUnwrap(picture.premultipliedBGRA(width: picture.width / 8, height: picture.height / 8, isTurned: false, isCancelled: { false }) {
                tiles.append($0)
                return planes($0, UInt8(tiles.count))
            })
            XCTAssertEqual(tiles.count, count, name)
            XCTAssertEqual(tiles.flatMap(\.data), Array(bytes.suffix(tiles.reduce(0) { $0 + $1.data.count })), name)
            let start = try XCTUnwrap(Data(bytes).range(of: Data(settings.utf8))).upperBound
            for tile in tiles {
                XCTAssertEqual([tile.width, tile.height], count == 1 ? [96, 64] : [512, 512], name)
                XCTAssertEqual(tile.isAV1, settings == "av1C", name)
                XCTAssertEqual(tile.configuration, Array(bytes[start ..< start + Int(bytes[start - 5]) - 8]), name)
            }
            guard count == 48 else { continue }
            let levels = (0 ..< 48).map { Int(drawn[($0 / 8 * 64 * 504 + $0 % 8 * 64) * 4]) }
            XCTAssertEqual(levels, Array(1 ... 48))
        }
    }

    func testTheCutTheTurnAndTheSizeReachTheCanvas() throws {
        let cut = [90, 1, 60, 1, 2, 1, -1, 1].flatMap { (value: Int32) in stride(from: 24, through: 0, by: -8).map { UInt8(truncatingIfNeeded: value >> Int32($0)) } }
        let picture = try XCTUnwrap(HEIFPicture(try sample("odd.heic", [("clap", cut), ("irot", [3])])))
        XCTAssertEqual([picture.width, picture.height, picture.orientation], [90, 60, 6])
        XCTAssertEqual(HEIFPicture(try sample("odd.heic", [("irot", [1])]))?.orientation, 8)
        func drawn(_ width: Int, _ height: Int, isTurned: Bool) -> [UInt8]? {
            picture.premultipliedBGRA(width: width, height: height, isTurned: isTurned, isCancelled: { false }) { tile in
                let luma = (0 ..< tile.width * tile.height).map { UInt8(($0 % tile.width + 2 * ($0 / tile.width)) % 256) }
                return HEIFPlanes(width: tile.width, height: tile.height, chromaWidth: 0, chromaHeight: 0, luma: luma, blue: [], red: [], matrix: 6, isFullRange: true)
            }
        }
        let plain = try XCTUnwrap(drawn(90, 60, isTurned: false)), turned = try XCTUnwrap(drawn(90, 60, isTurned: true))
        XCTAssertEqual([plain.count, turned.count], [90 * 60 * 4, 90 * 60 * 4])
        XCTAssertEqual([0, 89, 59 * 90].map { Int(plain[$0 * 4]) }, [14, 103, 132])
        XCTAssertEqual([0, 59, 89 * 60].map { Int(turned[$0 * 4]) }, [132, 14, 221])
        XCTAssertEqual(drawn(45, 20, isTurned: false)?.count, 45 * 20 * 4)
        XCTAssertNil(drawn(91, 60, isTurned: false))
        XCTAssertNil(drawn(0, 1, isTurned: false))
    }

    func testTheColorOfTheFileOrOfTheStreamReachesTheCanvas() throws {
        func picture(_ color: [UInt8], _ name: String = "nclx") throws -> HEIFPicture { try XCTUnwrap(HEIFPicture(try sample("odd.heic", [("colr", Array(name.utf8) + color)]))) }
        let wide = try picture([0, 12, 0, 13, 0, 1, 0]), standard = try picture([0, 1, 0, 13, 0, 6, 0x80])
        XCTAssertEqual([wide.colorSpace, standard.colorSpace], [.displayP3, .sRGB])
        XCTAssertEqual(pixel(wide) { planes($0, 63, 102, 240) }, [255, 0, 0, 255])
        XCTAssertEqual(pixel(standard) { planes($0, 180, 100, 170, matrix: 1, isFullRange: false) }, [239, 160, 130, 255])
        let unnamed = try picture([], "free")
        XCTAssertEqual(pixel(unnamed) { planes($0, 20, 30, 40, matrix: 0) }, [40, 20, 30, 255])
        XCTAssertEqual(pixel(unnamed) { planes($0, 81, 90, 240, isFullRange: false) }, [254, 0, 0, 255])
        let bytes = try sample("p3-turned.heic"), profile = try XCTUnwrap(HEIFPicture(bytes)), start = try XCTUnwrap(Data(bytes).range(of: Data("prof".utf8))).upperBound
        XCTAssertEqual(profile.colorSpace, .profile(Data(bytes[start ..< start + 536])))
        XCTAssertNotEqual(pixel(profile) { planes($0, 180, 100, 170) }, [239, 160, 130, 255])
    }

    func testTheAlphaPictureReachesTheCanvas() throws {
        var levels: [UInt8] = [200, 51]
        XCTAssertEqual(pixel(try XCTUnwrap(HEIFPicture(try sample("alpha.heic")))) { planes($0, levels.removeFirst()) }, [40, 40, 40, 51])
    }

    func testTheReservationCoversARowOfCellsAndOneAlignedFrame() throws {
        for (name, bytes) in [("odd.heic", 8_879_782), ("plain.avif", 8_874_136), ("alpha-large.heic", 21_586_620), ("mp12.heic", 19_890_666)] {
            XCTAssertEqual(try XCTUnwrap(HEIFPicture(try sample(name))).bufferBytes, bytes, name)
        }
    }

    func testAFailedTilePlanesOfAnotherSizeAndACancelledRequestGiveNothing() throws {
        let picture = try XCTUnwrap(HEIFPicture(try sample("alpha-large.heic")))
        var calls = 0
        func drawn(isCancelled: () -> Bool = { false }, decode: (HEIFTile) -> HEIFPlanes?) -> [UInt8]? {
            calls = 0
            return picture.premultipliedBGRA(width: 8, height: 8, isTurned: false, isCancelled: isCancelled) {
                calls += 1
                return decode($0)
            }
        }
        XCTAssertNotNil(drawn { planes($0, 1) })
        XCTAssertEqual(calls, 12)
        XCTAssertNil(drawn { calls == 3 ? nil : planes($0, 1) })
        XCTAssertEqual(calls, 3)
        XCTAssertNil(drawn { _ in HEIFPlanes(width: 2, height: 2, chromaWidth: 1, chromaHeight: 1, luma: [1, 1, 1, 1], blue: [128], red: [128], matrix: 6, isFullRange: true) })
        XCTAssertNil(drawn(isCancelled: { calls > 0 }) { planes($0, 1) })
        XCTAssertEqual(calls, 1)
        XCTAssertNil(HEIFPlanes(width: 4, height: 4, chromaWidth: 3, chromaHeight: 2, luma: [UInt8](repeating: 0, count: 16), blue: [0], red: [0], matrix: 6, isFullRange: true))
        XCTAssertNil(HEIFPlanes(width: 4, height: 4, chromaWidth: 0, chromaHeight: 0, luma: [0], blue: [], red: [], matrix: 6, isFullRange: true))
    }
}

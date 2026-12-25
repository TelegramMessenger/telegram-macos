import Foundation
@testable import ImageDecodeHEIF
import ImageDecodeHEIFNative
import ImageDecodeHEIFTiles
import XCTest

final class HEIFTilesTests: XCTestCase {
    private func sample(_ name: String) throws -> [UInt8] {
        let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("ImageDecodeHEIFTests/Samples")
        return [UInt8](try Data(contentsOf: samples.appendingPathComponent(name)))
    }

    private func pixels(_ picture: HEIFPicture, width: Int, height: Int, isTurned: Bool) -> [UInt8]? {
        let tiles = HEIFTileDecoder()
        return picture.premultipliedBGRA(width: width, height: height, isTurned: isTurned, isCancelled: { false }, decode: tiles.decode)
    }

    private func tile(_ name: String) throws -> HEIFTile {
        let picture = try XCTUnwrap(HEIFPicture(try sample(name)), name)
        let layer = picture.colour, coded = layer.pictures[0]
        return HEIFTile(isAV1: layer.codec == .av1, width: layer.cell.width, height: layer.cell.height, configuration: Array(picture.bytes[coded.configuration]), data: coded.data.flatMap { picture.bytes[$0] })
    }

    private func decodes(_ data: [UInt8], _ configuration: [UInt8], width: Int32, height: Int32) -> Bool {
        let decoder = image_decode_heif_open(false, configuration, configuration.count, width, height)
        defer { image_decode_heif_close(decoder) }
        var picture = ImageDecodeHEIFPicture()
        return decoder.map { image_decode_heif_decode($0, data, data.count, &picture) } ?? false
    }

    func testASecondSequenceSetBehindAStartCodeIsRefused() throws {
        let honest = try tile("p3-turned.heic"), large = try tile("small-cell.heic")
        let sets = [
            "40010c01ffff01600000030090000003000003005d959409",
            "42010101600000030090000003000003005da0020080301c03c300b0e595952930bc05a02000000300200000030321",
            "4401c0718312",
        ].map { hex in stride(from: 0, to: hex.count, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16) ?? 0 } }
        let filler: [UInt8] = [0x4c, 0x01, 0xff] + sets.flatMap { [0, 0, 1] + $0 }
        let data = [0, 0, 0, UInt8(filler.count)] + filler + large.data
        XCTAssertFalse(HEIFBitstream.holdsOnePicture(isAV1: false, configuration: honest.configuration, data: data))
        XCTAssertTrue(decodes(data, honest.configuration, width: 1024, height: 768))
        XCTAssertFalse(decodes(data, honest.configuration, width: 192, height: 192))
    }

    func testATileThatAsksForASecondFrameIsRefused() throws {
        let large = try tile("small-cell.heic")
        let grain: [UInt8] = [0, 0, 0, 11, 0x4e, 0x01, 0x13, 0x06, 0x00, 0x20, 0x00, 0x00, 0xff, 0xa0, 0x80]
        XCTAssertTrue(decodes(large.data, large.configuration, width: 1024, height: 768))
        XCTAssertFalse(decodes(large.data + large.data, large.configuration, width: 1024, height: 768))
        XCTAssertTrue(HEIFBitstream.holdsOnePicture(isAV1: false, configuration: large.configuration, data: grain + large.data))
        XCTAssertFalse(decodes(grain + large.data, large.configuration, width: 1024, height: 768))
    }

    func testATileOfManyUnitsIsRefusedByTheTileDecoder() throws {
        let large = try tile("small-cell.heic")
        func isDecoded(fillers: Int) -> Bool {
            let data = large.data + [[UInt8]](repeating: [0, 0, 0, 2, 0x4c, 0x01], count: fillers).flatMap { $0 }
            return HEIFTileDecoder().decode(HEIFTile(isAV1: false, width: 1024, height: 768, configuration: large.configuration, data: data)) != nil
        }
        XCTAssertTrue(isDecoded(fillers: 1023))
        XCTAssertFalse(isDecoded(fillers: 1024))
    }

    func testEverySampleGivesAWholePicture() throws {
        for name in ["mp12.heic", "mp48.heic", "p3-turned.heic", "odd.heic", "alpha.heic", "alpha-large.heic", "alpha.avif", "plain.avif"] {
            let picture = try XCTUnwrap(HEIFPicture(try sample(name)), name)
            let buffer = try XCTUnwrap(pixels(picture, width: picture.width, height: picture.height, isTurned: false), name)
            XCTAssertEqual(buffer.count, picture.width * picture.height * 4, name)
            if let path = ProcessInfo.processInfo.environment["HEIF_DUMP"] {
                try Data(buffer).write(to: URL(fileURLWithPath: path).appendingPathComponent("\(name).\(picture.width)x\(picture.height).bgra"))
                let turned = try XCTUnwrap(pixels(picture, width: picture.width, height: picture.height, isTurned: true), name)
                let size = picture.orientation > 4 ? "\(picture.height)x\(picture.width)" : "\(picture.width)x\(picture.height)"
                try Data(turned).write(to: URL(fileURLWithPath: path).appendingPathComponent("\(name).turned.\(size).bgra"))
            }
        }
    }

    func testAPictureLargerThanItsDeclaredCellIsRefused() throws {
        for name in ["small-cell.heic", "small-cell.avif"] {
            let picture = try XCTUnwrap(HEIFPicture(try sample(name)), name)
            XCTAssertEqual([picture.width, picture.height], [64, 64], name)
            XCTAssertNil(pixels(picture, width: 64, height: 64, isTurned: false), name)
        }
    }

    func testTheLimitOfOneCellSizeIsNotKeptForAnother() throws {
        let decoder = HEIFTileDecoder()
        for name in ["small-cell.avif", "small-cell.heic"] {
            let picture = try XCTUnwrap(HEIFPicture(try sample(name)), name)
            let layer = picture.colour, coded = layer.pictures[0]
            func tile(_ width: Int, _ height: Int) -> HEIFTile {
                HEIFTile(isAV1: layer.codec == .av1, width: width, height: height, configuration: Array(picture.bytes[coded.configuration]), data: coded.data.flatMap { picture.bytes[$0] })
            }
            XCTAssertNil(decoder.decode(tile(64, 64)), name)
            XCTAssertNotNil(decoder.decode(tile(1024, 768)), name)
            XCTAssertNil(decoder.decode(tile(64, 64)), name)
        }
    }

    func testDamagedSamplesAreRefusedOrDecodedToTheirSize() throws {
        var generator = SystemRandomNumberGenerator()
        var decoded = 0, refused = 0
        for name in ["p3-turned.heic", "odd.heic", "alpha.heic", "alpha.avif", "plain.avif"] {
            let original = try sample(name)
            for round in 0 ..< 400 {
                var bytes = original
                if round % 4 == 0 { bytes.removeLast(Int.random(in: 1 ..< bytes.count, using: &generator)) }
                for _ in 0 ..< 1 + round % 16 where round % 4 != 0 {
                    bytes[Int.random(in: bytes.count / 4 ..< bytes.count, using: &generator)] = UInt8.random(in: 0 ... 255, using: &generator)
                }
                guard let picture = HEIFPicture(bytes), picture.width <= 4096, picture.height <= 4096 else { refused += 1; continue }
                if let buffer = pixels(picture, width: picture.width, height: picture.height, isTurned: false) {
                    XCTAssertEqual(buffer.count, picture.width * picture.height * 4, name)
                    decoded += 1
                } else {
                    refused += 1
                }
            }
        }
        XCTAssertGreaterThan(decoded, 0)
        XCTAssertGreaterThan(refused, 0)
    }
}

import Foundation
import XCTest
@testable import PlatformServices

final class PlatformPhotoJPEGTests: XCTestCase {
    private enum Picture {
        case noise, flat, waves, checks, dots, grain, mesh, tiles, ties
    }

    private func pixels(_ picture: Picture, _ width: Int, _ height: Int) -> [UInt8] {
        var bytes: [UInt8] = []
        func random(_ index: Int) -> UInt8 {
            let mixed = UInt32(index + 1) &* 2_654_435_761
            return UInt8(truncatingIfNeeded: (mixed ^ mixed >> 15) &* 2_246_822_519 >> 21)
        }
        for y in 0 ..< height {
            for x in 0 ..< width {
                for channel in 0 ..< 3 {
                    switch picture {
                    case .noise:
                        bytes.append(random(y * width + x + channel * 7_919))
                    case .flat:
                        bytes.append([200, 30, 90][channel])
                    case .waves:
                        let ramp = (x * (channel + 2) + y * 3) % 256
                        bytes.append(UInt8(ramp < 128 ? ramp * 2 : 511 - ramp * 2))
                    case .checks:
                        bytes.append((x / 3 + y / 5 + channel) % 2 == 0 ? 0 : 255)
                    case .dots:
                        bytes.append((x * 7 + y * 31) % 211 == channel ? 255 : 40)
                    case .grain:
                        bytes.append(UInt8((x + y) / 4 % 128) + random(y * width + x + channel * 7_919) % 32)
                    case .mesh:
                        bytes.append((x + y) % 2 == (x / 8 + y / 8 * channel) % 2 ? 0 : 255)
                    case .tiles:
                        bytes.append(UInt8(x % 8 * 3 + y % 8 * 3))
                    case .ties:
                        bytes.append([[0, 52, 184], [0, 62, 229], [20, 193, 2], [0, 183, 27]][x / 16 % 4][2 - channel])
                    }
                }
                bytes.append(UInt8(truncatingIfNeeded: x))
            }
        }
        return bytes
    }

    private func opaqueRGBA(_ bytes: [UInt8]) -> [UInt8] {
        var result = bytes
        for offset in stride(from: 0, to: bytes.count, by: 4) {
            result.swapAt(offset, offset + 2)
            result[offset + 3] = 255
        }
        return result
    }

    private func file(_ bytes: [UInt8], _ width: Int, _ height: Int, quality: Float, layout: PlatformPhotoJPEG.Layout = .bgrx) -> Data? {
        PlatformPhotoJPEG.encode(width: width, height: height, quality: quality, layout: layout) {
            Array(bytes[$0.lowerBound * width * 4 ..< $0.upperBound * width * 4])
        }
    }

    private func digest(_ file: Data) -> UInt64 {
        file.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }

    func testFilesHaveTheBytesOfMozjpeg() throws {
        let cases: [(Picture, Int, Int, Float, Int, UInt64)] = [
            (.noise, 1, 1, 0.83, 521, 15_199_810_372_680_262_017),
            (.flat, 1, 1, 1, 522, 13_482_250_123_653_047_042),
            (.noise, 8, 8, 1, 717, 9_073_442_571_189_590_093),
            (.noise, 9, 17, 0.5, 649, 7_816_940_995_406_073_611),
            (.waves, 16, 16, 0.83, 538, 18_100_937_663_563_434_748),
            (.checks, 17, 33, 0.29, 753, 9_461_942_950_580_028_771),
            (.waves, 40, 1, 0.92, 575, 11_121_806_519_922_237_383),
            (.checks, 1, 40, 0.6, 621, 14_132_137_478_321_758_746),
            (.noise, 67, 45, 0.83, 2959, 6_713_158_655_084_546_285),
            (.noise, 48, 32, 1, 2751, 5_530_949_506_823_775_009),
            (.waves, 101, 77, 0.83, 1784, 3_086_097_908_605_113_788),
            (.waves, 99, 50, 0, 602, 5_289_715_343_224_536_559),
            (.checks, 64, 64, 1, 5028, 6_598_843_415_459_142_304),
            (.flat, 200, 120, 0.2, 684, 4_346_470_399_218_104_350),
            (.waves, 130, 95, 0.99, 6230, 3_998_060_287_197_647_659),
            (.grain, 240, 135, 0.83, 5591, 10_249_605_599_512_921_664),
            (.grain, 175, 90, 1, 14735, 12_753_338_659_929_222_622),
            (.dots, 300, 200, 0.83, 12146, 3_859_069_083_436_621_058),
            (.dots, 129, 131, 1, 15653, 11_722_803_777_819_449_735),
            (.mesh, 160, 96, 0.83, 3502, 5_886_291_166_072_045_938),
            (.mesh, 90, 58, 1, 2960, 7_398_457_785_932_986_716),
            (.noise, 160, 90, 0.95, 16045, 507_876_851_801_100_702),
            (.noise, 131, 119, 0.7, 9028, 18_340_007_320_542_915_357),
            (.tiles, 176, 176, 0.83, 2033, 1_131_083_357_481_787_792),
            (.ties, 64, 16, 1, 543, 4_963_539_084_395_800_479),
        ]
        for (picture, width, height, quality, count, expected) in cases {
            let encoded = try XCTUnwrap(file(pixels(picture, width, height), width, height, quality: quality))
            XCTAssertEqual(encoded.count, count, "\(picture) \(width)x\(height) at \(quality)")
            XCTAssertEqual(digest(encoded), expected, "\(picture) \(width)x\(height) at \(quality)")
        }
    }

    func testTransparentPicturesKeepTheirBytes() throws {
        let cases: [(Picture, Int, Int, Float, Int, UInt64)] = [
            (.grain, 240, 135, 0.83, 5036, 16_432_240_800_329_470_957),
            (.dots, 129, 131, 1, 6385, 5_569_291_722_056_717_552),
            (.noise, 160, 90, 0.95, 9946, 16_222_484_442_163_273_464),
            (.flat, 640, 40, 1, 3236, 1_325_161_562_259_407_857),
        ]
        for (picture, width, height, quality, count, expected) in cases {
            let encoded = try XCTUnwrap(file(pixels(picture, width, height), width, height, quality: quality, layout: .premultipliedRGBA))
            XCTAssertEqual(encoded.count, count, "\(picture) \(width)x\(height) at \(quality)")
            XCTAssertEqual(digest(encoded), expected, "\(picture) \(width)x\(height) at \(quality)")
        }
    }

    func testBothLayoutsGiveTheSameFileAndTransparencyIsWhite() throws {
        let source = pixels(.waves, 21, 19)
        let expected = try XCTUnwrap(file(source, 21, 19, quality: 0.83))
        XCTAssertEqual(file(opaqueRGBA(source), 21, 19, quality: 0.83, layout: .premultipliedRGBA), expected)
        let clear: [UInt8] = [0, 0, 0, 0, 99, 20, 5, 128, 255, 255, 255, 10], white: [UInt8] = [255, 255, 255, 0, 132, 147, 226, 0, 255, 255, 255, 0]
        XCTAssertEqual(file(clear, 3, 1, quality: 1, layout: .premultipliedRGBA), file(white, 3, 1, quality: 1))
    }

    func testPlatformsWithoutAnEncoderUseTheWriterForUntaggedPhotos() throws {
        let platform = Platform.headless(), source = pixels(.noise, 33, 18)
        let image = try XCTUnwrap(PlatformImage(width: 33, height: 18, pixels: PlatformPixels(premultipliedRGBA: Data(opaqueRGBA(source))))).storage.identity
        for quality: Float in [0, 0.29, 0.6, 0.83, 1] {
            XCTAssertEqual(try XCTUnwrap(platform.jpegData(image, quality: quality)), file(source, 33, 18, quality: quality))
        }
        XCTAssertNotEqual(platform.jpegData(image, quality: 0.83, preservingColorProfile: true), file(source, 33, 18, quality: 0.83))
    }

    func testQualityIsCutToAWholePercentAndLimited() throws {
        let source = pixels(.waves, 24, 24)
        XCTAssertEqual(file(source, 24, 24, quality: 0.839), file(source, 24, 24, quality: 0.83))
        XCTAssertNotEqual(file(source, 24, 24, quality: 0.84), file(source, 24, 24, quality: 0.83))
        XCTAssertEqual(file(source, 24, 24, quality: -5), file(source, 24, 24, quality: 0.01))
        XCTAssertEqual(file(source, 24, 24, quality: 40), file(source, 24, 24, quality: 1))
        for quality in [Float.nan, .infinity, -.infinity] { XCTAssertNil(file(source, 24, 24, quality: quality)) }
    }

    func testSizesOutsideTheFormatAndShortRowsGiveNoFile() {
        let empty: (Range<Int>) -> [UInt8] = { _ in [] }
        for (width, height) in [(0, 1), (1, 0), (-1, 4), (65_501, 1), (1, 65_501), (65_500, 8_197), (Int.max, 1), (1, Int.max), (8, 8)] {
            XCTAssertNil(PlatformPhotoJPEG.encode(width: width, height: height, quality: 0.8, layout: .bgrx, rows: empty))
        }
        XCTAssertTrue(PlatformPhotoJPEG.fits(width: 65_500, height: 8_196))
        XCTAssertFalse(PlatformPhotoJPEG.fits(width: 65_500, height: 8_197))
        XCTAssertNil(PlatformPhotoJPEG.encode(width: 8, height: 20, quality: 0.8, layout: .bgrx) { [UInt8](repeating: 1, count: $0.lowerBound == 0 ? 512 : 127) })
    }

    func testRowsAreAskedForOnceAndInOrder() {
        var asked: [Range<Int>] = []
        XCTAssertNotNil(PlatformPhotoJPEG.encode(width: 5, height: 37, quality: 0.8, layout: .bgrx) {
            asked.append($0)
            return [UInt8](repeating: 77, count: $0.count * 20)
        })
        XCTAssertEqual(asked, [0 ..< 16, 16 ..< 32, 32 ..< 37])
    }

    func testRunsOfEmptyBlocksEndAtTheLimitOfTheFormat() {
        let plane = PhotoJPEGPlane(columns: 40_000, rows: 1, table: [UInt8](repeating: 1, count: 64))
        var first = PhotoJPEGScan(), refined = PhotoJPEGScan(), buffer = PhotoJPEGScan.buffer(columns: 40_000)
        first.addCoefficients(of: plane, from: 1, through: 63, shift: 1, buffer: &buffer)
        refined.refineCoefficients(of: plane, from: 1, through: 63, shift: 0, buffer: &buffer)
        for var scan in [first, refined] {
            scan.flushRun()
            let table = scan.table(0, id: 0x10)
            XCTAssertEqual(table.definition, [0x10, 1, 1] + [UInt8](repeating: 0, count: 14) + [0xc0, 0xe0])
            var file = Data()
            scan.write([table], to: &file)
            XCTAssertEqual(file, Data([0b1011_1111, 0xff, 0, 0b0110_0010, 0b0000_1111]))
        }
    }

    func testStuffingCanFillTheBufferOnBothAWordAndThePaddedTail() {
        var writer = JPEGScanWriter(capacity: 8)
        var file = Data()
        XCTAssertFalse(writer.put(0, bits: 0xffff, length: 16))
        XCTAssertTrue(writer.put(0, bits: 0xffff, length: 16))
        writer.move(to: &file)
        let stuffed = Data([0xff, 0, 0xff, 0, 0xff, 0, 0xff, 0])
        XCTAssertEqual(file, stuffed)
        writer.put(0, bits: 0xffff, length: 16)
        writer.put(0, bits: 0x1ff, length: 9)
        writer.finish(to: &file)
        XCTAssertEqual(file, stuffed + stuffed)
    }

    func testCodesHaveTheLengthsOfMozjpegAndNeverMoreThanSixteenBits() {
        var counts = [1, 1]
        while counts.count < 30 { counts.append(counts[counts.count - 1] + counts[counts.count - 2]) }
        let symbols: [UInt8] = [28, 29, 26, 27, 24, 25, 22, 23, 20, 21, 18, 19, 16, 17, 14, 15, 12, 13, 10, 11, 8, 9, 6, 7, 4, 5, 0, 2, 3, 1]
        XCTAssertEqual(PhotoJPEGScan.table(counts, id: 7).definition, [7, 0, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 1] + symbols)
        while counts.count < 60 { counts.append(counts[counts.count - 1] + counts[counts.count - 2]) }
        let definition = PhotoJPEGScan.table(counts, id: 0).definition
        let lengths = (1 ... 16).flatMap { [Int](repeating: $0, count: Int(definition[$0])) }
        XCTAssertEqual(lengths.count, 60)
        XCTAssertLessThan(lengths.reduce(0) { $0 + 1 << (16 - $1) }, 1 << 16)
    }
}

import Foundation
import ImageDecodeHEIF
import XCTest

final class HEIFPictureTests: XCTestCase {
    private struct Shown: Equatable {
        var type = "public.heic"
        var width = 96
        var height = 64
        var orientation = 1
        var hasAlpha = false
    }

    private func shown(_ bytes: [UInt8]) -> Shown? {
        HEIFPicture(bytes).map { Shown(type: $0.type, width: $0.width, height: $0.height, orientation: $0.orientation, hasAlpha: $0.hasAlpha) }
    }

    private func sample(_ name: String) throws -> [UInt8] {
        [UInt8](try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Samples/" + name)))
    }

    private func turn(_ quarters: UInt8) -> (String, [UInt8]) { ("irot", [quarters]) }
    private func mirror(_ axis: UInt8) -> (String, [UInt8]) { ("imir", [axis]) }

    func testPhotosMadeByImageIOReportWhatImageIOReports() throws {
        let expected: [(String, Shown)] = [
            ("odd.heic", Shown(width: 101, height: 67)),
            ("p3-turned.heic", Shown(orientation: 6)),
            ("alpha.heic", Shown(hasAlpha: true)),
            ("alpha-large.heic", Shown(width: 1200, height: 900, hasAlpha: true)),
            ("mp12.heic", Shown(width: 4032, height: 3024, orientation: 6)),
            ("mp48.heic", Shown(width: 8064, height: 6048)),
            ("plain.avif", Shown(type: "public.avif")),
            ("alpha.avif", Shown(type: "public.avif", hasAlpha: true)),
        ]
        for (name, picture) in expected {
            XCTAssertEqual(shown(try sample(name)), picture, name)
        }
    }

    func testRotationAndMirroringGiveTheOrientationThatImageIOGives() {
        let cases: [([(String, [UInt8])], Int)] = [
            ([], 1), ([turn(0)], 1), ([turn(1)], 8), ([turn(2)], 3), ([turn(3)], 6),
            ([mirror(0)], 4), ([mirror(1)], 2),
            ([turn(0), mirror(0)], 4), ([turn(1), mirror(0)], 5), ([turn(2), mirror(0)], 2), ([turn(3), mirror(0)], 7),
            ([turn(0), mirror(1)], 2), ([turn(1), mirror(1)], 7), ([turn(2), mirror(1)], 4), ([turn(3), mirror(1)], 5),
            ([mirror(0), turn(1)], 7), ([mirror(1), turn(1)], 5), ([mirror(0), turn(3)], 5), ([mirror(1), turn(3)], 7),
        ]
        for (transforms, orientation) in cases {
            let name = transforms.map { "\($0.0) \($0.1[0])" }.joined(separator: ", ")
            XCTAssertEqual(shown(HEIFWriter.single(transforms: transforms).written()), Shown(orientation: orientation), name)
        }
    }

    func testACleanApertureCutsTheSizeInTheOrderOfTheFile() {
        let cut = Shown(width: 80, height: 60)
        XCTAssertEqual(shown(HEIFWriter.single(transforms: [HEIFWriter.aperture(80, 60)]).written()), cut)
        XCTAssertEqual(shown(HEIFWriter.single(transforms: [HEIFWriter.aperture(80, 60, -8, -2)]).written()), cut)
        XCTAssertEqual(shown(HEIFWriter.single(transforms: [HEIFWriter.aperture(80, 60), turn(1), mirror(0)]).written()), Shown(width: 80, height: 60, orientation: 5))
        XCTAssertEqual(shown(HEIFWriter.single(transforms: [turn(1), HEIFWriter.aperture(60, 80)]).written()), Shown(width: 80, height: 60, orientation: 8))
        XCTAssertNil(shown(HEIFWriter.single(transforms: [turn(1), HEIFWriter.aperture(80, 60)]).written()))
        XCTAssertNil(shown(HEIFWriter.single(transforms: [HEIFWriter.aperture(200, 60)]).written()))
        XCTAssertNil(shown(HEIFWriter.single(transforms: [HEIFWriter.aperture(80, 60, 9, 0)]).written()))
        XCTAssertNil(shown(HEIFWriter.single(transforms: [HEIFWriter.aperture(80, 60, -9, 0)]).written()))
    }

    func testTheBrandsNameTheTypeAsImageIODoes() {
        let cases: [(String, [String], String?)] = [
            ("heic", ["mif1", "heic"], "public.heic"), ("heix", ["mif1"], "public.heic"), ("mif1", ["mif1", "heic"], "public.heic"),
            ("mif1", ["mif1", "miaf"], "public.heif"), ("mif1", ["mif1", "avif"], "public.heif"), ("mif1", ["hevc"], "public.heif"),
            ("heim", ["mif1"], "public.heif"), ("heis", ["mif1"], "public.heif"), ("miaf", ["mif1", "heic"], "public.heic"),
            ("avif", ["mif1", "miaf"], "public.avif"), ("avif", ["mif1", "heic"], "public.heic"), ("heic", ["mif1", "avif"], "public.heic"),
            ("isom", ["isom", "iso2"], nil), ("msf1", ["mif1", "heic"], nil), ("avis", ["mif1", "avif"], nil),
        ]
        for (major, compatible, type) in cases {
            var writer = HEIFWriter.single()
            (writer.major, writer.compatible) = (major, compatible)
            XCTAssertEqual(shown(writer.written())?.type, type, "\(major) \(compatible)")
        }
    }

    func testTheTilesOfAGridMustCoverItsPicture() {
        let photo = HEIFWriter.tiles(columns: 8, rows: 6, width: 4032, height: 3024)
        XCTAssertEqual(shown(photo.written()), Shown(width: 4032, height: 3024))
        XCTAssertNil(shown(HEIFWriter.tiles(columns: 7, rows: 6, width: 4032, height: 3024).written()))
        XCTAssertNil(shown(HEIFWriter.tiles(columns: 9, rows: 6, width: 4032, height: 3024).written()))
        XCTAssertNil(shown(HEIFWriter.tiles(columns: 8, rows: 5, width: 4032, height: 3024).written()))
        var fewer = photo
        fewer.references[0].2.removeLast()
        XCTAssertNil(shown(fewer.written()))
        var other = photo
        other.properties.append(("av1C", [0x81, 0, 0x0c, 0]))
        other.items[3] = HEIFWriter.Item(kind: "av01", properties: [1, 4])
        XCTAssertNil(shown(other.written()))
        var uneven = photo
        uneven.properties.append(HEIFWriter.size(256, 512))
        uneven.items[3].properties = [4, 2]
        XCTAssertNil(shown(uneven.written()))
        XCTAssertNil(shown(HEIFWriter.tiles(columns: 32, rows: 33, width: 1024, height: 1056, side: 32).written()))
    }

    func testThePictureAndItsTilesStayUnderTheLimits() {
        XCTAssertEqual(shown(HEIFWriter.tiles(columns: 32, rows: 32, width: 1024, height: 1024, side: 32).written()), Shown(width: 1024, height: 1024))
        XCTAssertEqual(shown(HEIFWriter.tiles(columns: 20, rows: 20, width: 10000, height: 10000, side: 500).written()), Shown(width: 10000, height: 10000))
        XCTAssertNil(shown(HEIFWriter.tiles(columns: 20, rows: 20, width: 10001, height: 10000, side: 512).written()))
        XCTAssertNil(shown(HEIFWriter.tiles(columns: 2, rows: 2, width: 8001, height: 8001, side: 8000).written()))
        XCTAssertNil(shown(HEIFWriter.single(width: 65537, height: 1).written()))
        XCTAssertNil(shown(HEIFWriter.single(width: 10001, height: 10000).written()))
    }

    func testOnlyAnAlphaPictureOfTheSameSizeCountsAsAlpha() {
        var writer = HEIFWriter.single()
        writer.properties.append(HEIFWriter.auxiliary("urn:mpeg:hevc:2015:auxid:1"))
        writer.items.append(HEIFWriter.Item(properties: [1, 2, 3]))
        writer.references = [("auxl", 2, [1])]
        XCTAssertEqual(shown(writer.written()), Shown(hasAlpha: true))
        var depth = writer
        depth.properties[2] = HEIFWriter.auxiliary("urn:mpeg:hevc:2015:auxid:2")
        XCTAssertEqual(shown(depth.written()), Shown())
        var smaller = writer
        smaller.properties.append(HEIFWriter.size(48, 32))
        smaller.items[1].properties = [4, 2, 3]
        XCTAssertNil(shown(smaller.written()))
    }

    func testItRefusesWhatItCannotShowAsItIs() {
        func without(_ change: (inout HEIFWriter) -> Void) -> Shown? {
            var writer = HEIFWriter.single()
            change(&writer)
            return shown(writer.written())
        }
        XCTAssertEqual(without { _ in }, Shown())
        XCTAssertNil(without { $0.properties.append(("lsel", [0, 0])); $0.items[0].properties.append(3); $0.items[0].essential = [3] })
        XCTAssertEqual(without { $0.properties.append(("zzzz", [0, 0])); $0.items[0].properties.append(3) }, Shown())
        XCTAssertNil(without { $0.items[0].properties.append(9) })
        XCTAssertNil(without { $0.items[0].kind = "jpeg" })
        XCTAssertNil(without { $0.items[0].protection = 1 })
        XCTAssertNil(without { $0.items[0].external = 1 })
        XCTAssertNil(without { $0.items[0].method = 2 })
        XCTAssertNil(without { $0.items[0].offset = 1 << 30 })
        XCTAssertNil(without { $0.items[0].data = [] })
        XCTAssertNil(without { $0.primary = 2 })
        XCTAssertNil(without { $0.properties[0] = HEIFWriter.size(0, 64) })
        XCTAssertNil(without { $0.properties[0] = HEIFWriter.size(65536, 65536) })
        XCTAssertNil(without { $0.items[0].properties = [1] })
        XCTAssertNil(without { $0.items[0].properties = [2] })
    }

    func testTilesMayNotShareMoreBytesThanTheFileHas() {
        var writer = HEIFWriter.tiles(columns: 8, rows: 6, width: 4032, height: 3024)
        writer.items[0].data = [UInt8](repeating: 7, count: 4096)
        XCTAssertNotNil(shown(writer.written()))
        let whole = writer.written()
        let start = whole.count - 4096 - 47 * 6
        for index in 1 ..< 48 {
            writer.items[index].offset = start
            writer.items[index].data = writer.items[0].data
        }
        XCTAssertNil(shown(Array(writer.written().prefix(whole.count))))
    }

    func testTheListsOfTheContainerDoNotGrowWithRepeatedBoxes() {
        let repeats = [HEIFWriter.full("pitm", 0, 0, HEIFWriter.number(1, 2)), HEIFWriter.full("iinf", 0, 0, [0, 0]), HEIFWriter.full("iloc", 1, 0, [0x44, 0, 0, 0]),
                       HEIFWriter.box("iprp", []), HEIFWriter.full("iref", 0, 0, [])]
        for box in repeats {
            var writer = HEIFWriter.single()
            writer.moreBoxes = box
            XCTAssertNil(HEIFPicture(writer.written()))
        }
        func associations(_ count: Int) -> [UInt8] {
            var writer = HEIFWriter.single()
            writer.moreAssociations = HEIFWriter.full("ipma", 1, 0, HEIFWriter.number(count, 4) + (0 ..< count).flatMap { HEIFWriter.number(100 + $0, 4) + [0] })
            return writer.written()
        }
        XCTAssertNotNil(HEIFPicture(associations(4095)))
        XCTAssertNil(HEIFPicture(associations(4096)))
    }

    func testEveryCutAndTwentyThousandDamagedFilesEndWithoutHarm() throws {
        var built = HEIFWriter.tiles(columns: 4, rows: 3, width: 2000, height: 1500)
        built.properties.append(contentsOf: [turn(1), HEIFWriter.aperture(1400, 1900)])
        built.items[12].properties += [4, 5]
        let seeds = [try sample("alpha-large.heic"), try sample("alpha.heic"), try sample("p3-turned.heic"), try sample("alpha.avif"), built.written()]
        for seed in seeds {
            XCTAssertNotNil(shown(seed))
            for length in 0 ..< seed.count { _ = shown(Array(seed.prefix(length))) }
        }
        var state: UInt64 = 0x9e37_79b9_7f4a_7c15
        func random(_ below: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(state % UInt64(below))
        }
        let started = Date()
        var read = 0
        for round in 0 ..< 20_000 {
            var bytes = seeds[round % seeds.count]
            for _ in 0 ... random(8) {
                let at = random(bytes.count - 4)
                switch random(3) {
                case 0: bytes[at] = UInt8(truncatingIfNeeded: random(256))
                case 1: bytes.replaceSubrange(at ..< at + 4, with: [0xff, 0xff, 0xff, 0xff])
                default: bytes.replaceSubrange(at ..< at + 4, with: [0, 0, 0, UInt8(truncatingIfNeeded: random(12))])
                }
            }
            guard let picture = HEIFPicture(bytes) else { continue }
            read += 1
            XCTAssertTrue(picture.width > 0 && picture.height > 0 && picture.width * picture.height <= 100_000_000 && (1 ... 8).contains(picture.orientation))
        }
        XCTAssertGreaterThan(read, 0)
        XCTAssertLessThan(Date().timeIntervalSince(started), 60)
    }
}

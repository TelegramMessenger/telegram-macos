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

    private func check(_ writer: PhotoshopWriter, _ expected: [[UInt8]], within tolerance: Int = 0, _ message: String = "", line: UInt = #line) {
        for isPacked in [false, true] {
            var writer = writer
            writer.isPacked = isPacked
            guard let found = pixels(writer.file) else { return XCTFail("refused \(message)", line: line) }
            XCTAssertEqual(found.count, expected.count, message, line: line)
            for (pixel, wanted) in zip(found, expected) {
                XCTAssertTrue(zip(pixel, wanted + [255]).allSatisfy { abs(Int($0) - Int($1)) <= tolerance }, "\(message) \(pixel) \(wanted)", line: line)
            }
        }
    }

    private func deep(_ plane: [UInt8]) -> [UInt8] { plane.flatMap { [$0, 0x91] } }
    private func float(_ plane: [UInt8]) -> [UInt8] { plane.flatMap { PhotoshopWriter.number(Int((Float($0) / 255).bitPattern), 4) } }

    func testEveryModeLooksAsWithImageIO() {
        let gray = Self.red.map { [$0, $0, $0] }
        check(PhotoshopWriter(planes: Self.planes), Self.colors, "rgb")
        check(PhotoshopWriter(depth: 16, planes: Self.planes.map(deep)), Self.colors, within: 1, "rgb 16")
        check(PhotoshopWriter(depth: 32, planes: Self.planes.map(float)), Self.colors, "rgb 32")
        check(PhotoshopWriter(mode: 1, planes: [Self.red]), gray, "gray")
        check(PhotoshopWriter(mode: 1, depth: 32, planes: [float(Self.red)]), gray, "gray 32")
        check(PhotoshopWriter(mode: 8, planes: [Self.red], palette: [1, 2, 3]), gray, "duotone")
        let lab: [[UInt8]] = [[47, 0, 178], [127, 0, 0], [121, 119, 119], [0, 255, 255], [0, 237, 255], [0, 107, 87], [95, 40, 0], [113, 0, 0]]
        check(PhotoshopWriter(mode: 9, planes: Self.planes), lab, within: 2, "lab")
        check(PhotoshopWriter(mode: 9, depth: 16, planes: Self.planes.map(deep)), [[49, 0, 178]] + lab.dropFirst(), within: 2, "lab 16")
        check(PhotoshopWriter(width: 10, mode: 0, depth: 1, planes: [[0b1010_0000, 0b0100_0000, 0, 0b1000_0000]]),
              [0, 1, 0, 1, 1, 1, 1, 1, 1, 0, 1, 1, 1, 1, 1, 1, 1, 1, 0, 1].map { [UInt8](repeating: $0 * 255, count: 3) }, "bitmap")
        let palette = (0 ..< 768).map { UInt8(truncatingIfNeeded: $0 * 7 + $0 / 256) }
        check(PhotoshopWriter(mode: 2, planes: [Self.red], palette: palette), Self.red.map { index in (0 ..< 3).map { palette[$0 * 256 + Int(index)] } }, "indexed")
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

    func testIndexedTransparencyBeforeScaling() {
        let palette = [UInt8](repeating: 200, count: 768)
        var writer = PhotoshopWriter(width: 2, height: 1, mode: 2, planes: [[255, 0]], palette: palette, resources: [(1047, [0, 255])])
        for packed in [false, true] {
            writer.isPacked = packed
            XCTAssertEqual(PhotoshopPicture(writer.file)?.hasAlpha, true)
            XCTAssertEqual(pixels(writer.file), [[0, 0, 0, 0], [200, 200, 200, 255]])
            XCTAssertEqual(pixels(writer.file, width: 1), [[100, 100, 100, 127]])
        }
        for invalid: [UInt8] in [[], [0], [1, 0], [255, 255], [0, 255, 0]] {
            writer.resources = [(1047, invalid)]
            XCTAssertEqual(PhotoshopPicture(writer.file)?.hasAlpha, false)
            XCTAssertEqual(pixels(writer.file), [[200, 200, 200, 255], [200, 200, 200, 255]])
        }
        writer.resources = [(1047, [0, 0])]
        writer.planes.append([128, 255])
        writer.layers = PhotoshopWriter.layers(-1)
        check(writer, [[73, 73, 73, 128], [0, 0, 0, 0]], "indexed with alpha plane")
        check(PhotoshopWriter(planes: Self.planes, resources: writer.resources), Self.colors, "RGB ignores transparency index")
    }

    func testInkIsStoredTheOtherWayRound() {
        let full = [UInt8](repeating: 255, count: 8)
        check(PhotoshopWriter(mode: 4, planes: Self.planes + [full]), Self.colors)
        check(PhotoshopWriter(mode: 4, planes: Self.planes + [[UInt8](repeating: 0, count: 8)]), Self.colors.map { _ in [0, 0, 0] })
        check(PhotoshopWriter(mode: 4, depth: 16, planes: (Self.planes + [full]).map(deep)), Self.colors, within: 1)
    }

    func testOnlyTheTransparencyOfTheLayersIsAlpha() throws {
        let alpha: [UInt8] = [0, 255, 128, 255, 200, 255, 0, 128], color: [UInt8] = [90, 90, 90, 90, 90, 90, 90, 90]
        let expected = zip(color, alpha).map { UInt8((Int($0) * Int($1) + 127) / 255) }, whitened = zip(expected, alpha).map { 255 - $1 + $0 }
        let layered = PhotoshopWriter.layers(-1), flat = PhotoshopWriter.layers(2), transparency: [(number: Int, content: [UInt8])] = [(1053, [0, 0, 0, 0])], selection: [(number: Int, content: [UInt8])] = [(1053, [0, 0, 0, 6])]
        for (depth, layers, resources) in [(8, layered, []), (8, layered, transparency), (16, [], transparency)] {
            let planes = [whitened, whitened, whitened, alpha].map { depth == 8 ? $0 : $0.flatMap { [$0, $0] } }
            var writer = PhotoshopWriter(depth: depth, planes: planes, resources: resources, layers: layers)
            XCTAssertEqual(PhotoshopPicture(writer.file)?.hasAlpha, true)
            for (pixel, wanted) in try zip(XCTUnwrap(pixels(writer.file)), zip(expected, alpha)) {
                XCTAssertEqual(pixel[3], wanted.1)
                XCTAssertEqual(Int(pixel[0]), Int(wanted.0), accuracy: 1)
            }
            for (layers, resources) in [([], []), (flat, []), (flat, selection), (layered, selection)] {
                (writer.layers, writer.resources) = (layers, resources)
                XCTAssertEqual(PhotoshopPicture(writer.file)?.hasAlpha, false)
                XCTAssertEqual(pixels(writer.file), whitened.map { [$0, $0, $0, 255] })
            }
            writer.planes.removeLast()
            (writer.layers, writer.resources) = (layered, transparency)
            XCTAssertEqual(PhotoshopPicture(writer.file)?.hasAlpha, false)
        }
    }

    func testResourcesAreReadPastEachOther() {
        let turn: [UInt8] = [0x4d, 0x4d, 0, 42, 0, 0, 0, 8, 0, 1, 1, 0x12, 0, 3, 0, 0, 0, 1, 0, 6, 0, 0, 0, 0, 0, 0]
        var writer = PhotoshopWriter(planes: Self.planes, resources: [(1011, [1, 2, 3]), (1057, [0, 0, 0, 1, 1]), (1058, turn)])
        XCTAssertEqual(PhotoshopPicture(writer.file)?.orientation, 6)
        XCTAssertEqual(pixels(writer.file, isTurned: true).map { $0.map { Array($0.prefix(3)) } }, [4, 0, 5, 1, 6, 2, 7, 3].map { Self.colors[$0] })
        writer.resources[1].content[4] = 0
        XCTAssertNil(PhotoshopPicture(writer.file), "a file without a finished picture")
        writer.resources = [(1058, Array(turn.prefix(12)))]
        XCTAssertEqual(PhotoshopPicture(writer.file)?.orientation, 1)
    }

    func testASmallerPictureTakesTheMeanOfItsPixels() {
        let writer = PhotoshopWriter(mode: 1, planes: [[0, 100, 50, 50, 200, 100, 50, 250]])
        XCTAssertEqual(pixels(writer.file, width: 2, height: 1), [[100, 100, 100, 255], [100, 100, 100, 255]])
        XCTAssertNil(pixels(writer.file, width: 5))
        XCTAssertNil(PhotoshopPicture(writer.file)?.premultipliedBGRA(width: 4, height: 2, isTurned: false, isCancelled: { true }))
    }

    func testFilesThatCannotBeReadAreRefused() {
        let file = PhotoshopWriter(planes: Self.planes).file
        XCTAssertNotNil(PhotoshopPicture(file))
        XCTAssertNil(PhotoshopPicture(Array(file.dropLast())))
        func changed(_ offset: Int, _ bytes: [UInt8]) -> [UInt8] { Array(file.prefix(offset)) + bytes + Array(file.dropFirst(offset + bytes.count)) }
        for (offset, bytes) in [(0, [0x38, 0x42, 0x50, 0x54]), (4, [0, 2]), (12, [0, 2]), (12, [0, 57]), (14, [0, 0, 0, 0]), (14, [0x7f, 0xff, 0xff, 0xff]), (18, [0xff, 0xff, 0xff, 0xff]),
                                (22, [0, 1]), (22, [0, 7]), (24, [0, 7]), (24, [0, 5]), (24, [0, 2]), (26, [0xff, 0xff, 0xff, 0xff]), (30, [0, 0, 0xff, 0]), (34, [0, 0, 0xff, 0]), (38, [0, 2])] as [(Int, [UInt8])] {
            XCTAssertNil(PhotoshopPicture(changed(offset, bytes)), "\(offset) \(bytes)")
        }
    }

    func testDamagedFilesAreRefusedOrDrawnWithoutHarm() {
        var state: UInt64 = 41
        func next(_ limit: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % limit
        }
        for (mode, count) in [(3, 4), (1, 2), (2, 1), (4, 5), (9, 3)] {
            for isPacked in [false, true] {
                let planes = (0 ..< count).map { plane in (0 ..< 8).map { UInt8($0 * 9 + plane) } }
                let file = PhotoshopWriter(mode: mode, planes: planes, palette: mode == 2 ? [UInt8](repeating: 7, count: 768) : [], resources: [(1039, [UInt8](repeating: 1, count: 140)), (1058, [0x4d, 0x4d, 0, 42, 0, 0, 0, 8])],
                                           layers: PhotoshopWriter.layers(-1), isPacked: isPacked).file
                for length in 0 ..< file.count { _ = pixels(Array(file.prefix(length))) }
                for _ in 0 ..< 400 {
                    var damaged = file
                    for _ in 0 ... next(3) { damaged[next(damaged.count)] = UInt8(next(256)) }
                    if let picture = PhotoshopPicture(damaged), picture.width * picture.height < 4096 { XCTAssertEqual(pixels(damaged)?.count, picture.width * picture.height) }
                }
            }
        }
    }
}

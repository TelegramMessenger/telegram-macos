import Foundation
import ImageDecodeValidation
import XCTest

final class ImageDecodePDFImageHeaderTests: XCTestCase {
    private let libjpegFile = "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABALDA4MChAODQ4SERATGCgaGBYWGDEjJR0oOjM9PDkzODdASFxOQERXRTc4UG1RV19iZ2hnPk1xeXBkeFxlZ2P/wAALCAARACEBAREA/8QAFQABAQAAAAAAAAAAAAAAAAAAAAX/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/9oACAEBAAA/AJgAAAAP/9k="
    private let openJPEGFile = "AAAADGpQICANCocKAAAAFGZ0eXBqcDIgAAAAAGpwMiAAAAAtanAyaAAAABZpaGRyAAAADQAAABUAAQcHAAAAAAAPY29scgEAAAAAABEAAACcanAyY/9P/1EAKQAAAAAAFQAAAA0AAAAAAAAAAAAAABUAAAANAAAAAAAAAAAAAQcBAf9SAAwAAAABAAAEBAAB/1wABEBA/2QAJQABQ3JlYXRlZCBieSBPcGVuSlBFRyB2ZXJzaW9uIDIuNS40/5AACgAAAAAAKgAB/5PH1DIRUFSv8wZmDAAAAABhIS/49ygAAAADCQl//9k="
    private let sixteenBitOpenJPEGFile = "AAAADGpQICANCocKAAAAFGZ0eXBqcDIgAAAAAGpwMiAAAAAtanAyaAAAABZpaGRyAAAACwAAABMAAQ8HAAAAAAAPY29scgEAAAAAABEAAACoanAyY/9P/1EAKQAAAAAAEwAAAAsAAAAAAAAAAAAAABMAAAALAAAAAAAAAAAAAQ8BAf9SAAwAAAABAAAEBAAB/1wABECA/2QAJQABQ3JlYXRlZCBieSBPcGVuSlBFRyB2ZXJzaW9uIDIuNS40/5AACgAAAAAANgAB/5PP/DCQEVBUr8UNrxYAAAAAAwkJf9IdQAAAABhIS/8siAAAAAABhIS//9k="

    private func size(_ data: Data) -> [Int]? {
        ImageDecodePDFImageHeader(data).map { [$0.width, $0.height, $0.bitsPerComponent] }
    }

    private func frame(_ marker: UInt8 = 0xc0, width: Int = 640, height: Int = 480, depth: Int = 8, components: Int = 3, length: Int? = nil) -> [UInt8] {
        var body = validationBigEndianBytes(depth, 1) + validationBigEndianBytes(height, 2) + validationBigEndianBytes(width, 2) + validationBigEndianBytes(components, 1)
        body += (0 ..< components).flatMap { _ in [0xff, 0xd9, 0] as [UInt8] }
        return validationJPEGSegment(marker, body, length: length)
    }

    private func jpeg(_ segments: [UInt8]..., scan: [UInt8] = [0xff, 0xda]) -> Data {
        Data([0xff, 0xd8] + segments.joined() + scan)
    }

    private func box(_ type: String, _ body: [UInt8], length: Int? = nil) -> [UInt8] {
        validationBigEndianBytes(length ?? body.count + 8, 4) + Array(type.utf8) + body
    }

    private func imageHeader(_ type: String = "ihdr", width: Int = 640, height: Int = 480, depth: UInt8 = 7, rest: [UInt8] = [7, 0, 0]) -> [UInt8] {
        box("jp2h", box(type, validationBigEndianBytes(height, 4) + validationBigEndianBytes(width, 4) + validationBigEndianBytes(3, 2) + [depth] + rest))
    }

    private func codestream(left: Int = 0, top: Int = 0, right: Int = 640, bottom: Int = 480, depths: [UInt8] = [7, 7, 7], length: Int? = nil) -> [UInt8] {
        let area = [right, bottom, left, top].flatMap { validationBigEndianBytes($0, 4) }
        var bytes: [UInt8] = [0xff, 0x4f, 0xff, 0x51]
        bytes += validationBigEndianBytes(length ?? 38 + depths.count * 3, 2) + validationBigEndianBytes(0, 2) + area
        bytes += validationBigEndianBytes(0, 16) + validationBigEndianBytes(depths.count, 2)
        bytes += depths.flatMap { [$0, 1, 1] as [UInt8] }
        return bytes
    }

    private func container(_ boxes: [UInt8]...) -> Data {
        Data(box("jP  ", [0x0d, 0x0a, 0x87, 0x0a]) + box("ftyp", Array("jp2 ".utf8)) + boxes.joined())
    }

    func testReadsFilesOfRealEncoders() throws {
        let jpeg = try XCTUnwrap(Data(base64Encoded: libjpegFile)), jpeg2000 = try XCTUnwrap(Data(base64Encoded: openJPEGFile))
        XCTAssertEqual(size(jpeg), [33, 17, 8])
        XCTAssertEqual(size(jpeg2000), [21, 13, 8])
        XCTAssertEqual(size(try XCTUnwrap(Data(base64Encoded: sixteenBitOpenJPEGFile))), [19, 11, 16])
        let start = try XCTUnwrap(jpeg2000.range(of: Data([0xff, 0x4f, 0xff, 0x51]))).lowerBound
        XCTAssertEqual(size(Data(jpeg2000[start...])), [21, 13, 8])
        for data in [jpeg, jpeg2000] { XCTAssertEqual(size((Data([1, 2, 3]) + data).dropFirst(3)), size(data)) }
    }

    func testFindsTheJPEGFrameBehindOtherSegments() {
        let thumbnail = validationJPEGSegment(0xe1, [0xff, 0xd8] + frame(width: 9, height: 9) + [0xff, 0xda])
        XCTAssertEqual(size(jpeg(thumbnail, validationJPEGSegment(0xdb, [0]), validationJPEGSegment(0xc4, [0]), validationJPEGSegment(0xcc, [0]), frame(), validationJPEGSegment(0xdd, [0, 8]), validationJPEGSegment(0xfe, []))), [640, 480, 8])
        XCTAssertEqual(size(jpeg([0xff, 0xff], frame())), [640, 480, 8])
        XCTAssertEqual(size(jpeg([1, 2, 3, 0xff, 0], frame(), [4])), [640, 480, 8])
        XCTAssertEqual(size(jpeg([0xff, 0x01, 0xff, 0xd0, 0xff, 0xd7], frame())), [640, 480, 8])
        for length in 0 ... 2 { XCTAssertEqual(size(jpeg(validationJPEGSegment(0xe0, [], length: length), frame())), [640, 480, 8]) }
        XCTAssertEqual(size(jpeg(frame(width: 65535, height: 1, depth: 12, components: 1))), [65535, 1, 12])
    }

    func testAcceptsOnlyFramesThatStandAlone() {
        for marker in UInt8(0xc0) ... 0xcf where ![0xc4, 0xcc].contains(marker) {
            let expected = [0xc0, 0xc1, 0xc2, 0xc3, 0xc9, 0xca, 0xcb].contains(marker) ? [640, 480, 8] : nil
            XCTAssertEqual(size(jpeg(frame(marker))), expected, String(marker, radix: 16))
        }
        for marker: UInt8 in [0x02, 0xbf, 0xd8, 0xd9, 0xde, 0xdf, 0xf0, 0xfd] {
            XCTAssertNil(size(jpeg(frame(), validationJPEGSegment(marker, [0]))), String(marker, radix: 16))
        }
    }

    func testRejectsJPEGWithoutOneUsableFrame() {
        XCTAssertNil(size(jpeg()))
        XCTAssertNil(size(jpeg(frame(), frame())))
        XCTAssertNil(size(jpeg(frame(), scan: [])))
        for broken in [frame(width: 0), frame(height: 0), frame(depth: 0), frame(depth: 33), frame(components: 0), frame(length: 16), frame(length: 18)] {
            XCTAssertNil(size(jpeg(broken)))
        }
        XCTAssertNil(size(jpeg(validationJPEGSegment(0xe0, [0, 0], length: 200), frame())))
    }

    func testTheLargerJPEG2000SizeCounts() {
        XCTAssertEqual(size(container(imageHeader(), box("free", [1, 2]), box("jp2c", codestream()))), [640, 480, 8])
        XCTAssertEqual(size(container(imageHeader(width: 9, height: 9), box("jp2c", codestream()))), [640, 480, 8])
        XCTAssertEqual(size(container(imageHeader(width: 900, height: 700, depth: 15), box("jp2c", codestream()))), [900, 700, 16])
        XCTAssertEqual(size(container(imageHeader(depth: 255), box("jp2c", codestream(depths: [7, 0x8b, 3])))), [640, 480, 12])
        XCTAssertEqual(size(container(imageHeader(depth: 0x8b), box("jp2c", codestream()))), [640, 480, 12])
        XCTAssertEqual(size(Data(codestream(left: 140, top: 80, depths: [0]))), [500, 400, 1])
        XCTAssertEqual(size(Data(codestream(right: 65536, bottom: 65536, depths: [31]))), [65536, 65536, 32])
    }

    func testFollowsJPEG2000BoxLengths() {
        let long = validationBigEndianBytes(1, 4) + Array("jp2c".utf8) + validationBigEndianBytes(codestream().count + 16, 8) + codestream()
        XCTAssertEqual(size(container(imageHeader(), long)), [640, 480, 8])
        XCTAssertEqual(size(container(imageHeader(), box("jp2c", codestream(), length: 0))), [640, 480, 8])
        XCTAssertEqual(size(container(imageHeader(), box("jp2c", codestream(), length: 1 << 20))), [640, 480, 8])
        XCTAssertEqual(size(container(imageHeader(rest: []), box("jp2c", codestream()))), [640, 480, 8])
        XCTAssertNil(size(container(imageHeader(), box("jp2c", codestream(), length: 12))))
        for length in [2, 7, 0x7fff_ffff] { XCTAssertNil(size(container(imageHeader(), box("free", [], length: length), box("jp2c", codestream())))) }
        let negative = validationBigEndianBytes(1, 4) + Array("free".utf8) + validationBigEndianBytes(-16, 8)
        XCTAssertNil(size(container(imageHeader(), negative, box("jp2c", codestream()))))
    }

    func testRejectsJPEG2000WithoutOneUsableHeader() {
        XCTAssertNil(size(container(imageHeader())))
        XCTAssertNil(size(container(box("jp2c", codestream()))))
        XCTAssertNil(size(container(box("jp2c", codestream()), imageHeader())))
        XCTAssertNil(size(container(imageHeader(), imageHeader(), box("jp2c", codestream()))))
        XCTAssertNil(size(container(imageHeader("colr"), box("jp2c", codestream()))))
        XCTAssertNil(size(container(imageHeader(width: 0), box("jp2c", codestream()))))
        for broken in [[0xff, 0x4f, 0xff, 0x52] + codestream().dropFirst(4), codestream(left: 640), codestream(top: 481), codestream(right: 65537), codestream(bottom: 65537), codestream(depths: []), codestream(depths: [32]), codestream(length: 46)] {
            XCTAssertNil(size(Data(broken)))
            XCTAssertNil(size(container(imageHeader(), box("jp2c", broken))))
        }
    }

    func testRejectsTruncatedHeadersAndOtherData() {
        let picture = jpeg(validationJPEGSegment(0xe0, [0, 0]), frame()), stream = Data(codestream()), file = container(imageHeader(), box("jp2c", codestream()))
        for data in [picture, stream, file] {
            XCTAssertEqual(size(data), [640, 480, 8])
            for count in 0 ..< data.count { XCTAssertNil(size(data.prefix(count)), "\(count) of \(data.count)") }
        }
        XCTAssertNil(size(Data([0xff, 0xd7]) + picture.dropFirst(2)))
        for index in 0 ..< 12 {
            var damaged = file
            damaged[index] ^= 1
            XCTAssertNil(size(damaged), "\(index)")
        }
        XCTAssertNil(size(Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])))
        XCTAssertNil(size(Data("%PDF-1.7".utf8)))
    }
}

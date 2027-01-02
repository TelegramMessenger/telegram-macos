import ImageDecodeTIFF
import XCTest

final class TIFFPictureTests: XCTestCase {
    private func pixels(_ file: [UInt8], width: Int? = nil, height: Int? = nil, isTurned: Bool = false, jpeg: ([UInt8], Int, Int) -> [UInt8]? = { _, _, _ in nil }) -> [UInt8]? {
        guard let picture = TIFFPicture(file, page: 0), var pixels = picture.premultipliedBGRA(width: width ?? picture.width, height: height ?? picture.height, isTurned: isTurned, isCancelled: { false }, jpeg: jpeg) else { return nil }
        for index in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(index, index + 2) }
        return pixels
    }

    private func reds(_ file: [UInt8]) -> [UInt8]? {
        pixels(file).map { pixels in stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] } }
    }

    func testPicturesOfOtherWritersEqualWhatImageIOShows() throws {
        for (name, file, expected) in TIFFSample.pictures {
            let found = try XCTUnwrap(pixels(file), name)
            XCTAssertEqual(found.count, expected.count, name)
            XCTAssertLessThanOrEqual(zip(found, expected).map { abs(Int($0) - Int($1)) }.max() ?? 255, 2, name)
        }
        for (name, file) in TIFFSample.faxes {
            let found = try XCTUnwrap(reds(file), name)
            for (y, row) in TIFFSample.faxRows.enumerated() { XCTAssertEqual(found[y * 41 ..< y * 41 + 41].map { $0 == 0 ? "#" : "." }.joined(), row, "\(name) \(y)") }
        }
    }

    func testAlphaIsReadAsOnTheMac() {
        let color: [UInt8] = [200, 100, 50, 128]
        for (extra, expected) in [([1], [128, 100, 50, 128]), ([2], [100, 50, 25, 128]), ([0], [100, 50, 25, 128]), (nil, [100, 50, 25, 128])] as [([Int]?, [UInt8])] {
            var writer = TIFFWriter(1, 1, samples: 4, photometric: 2, cells: [color])
            writer.fields[338] = extra
            XCTAssertEqual(pixels(writer.file), expected)
            XCTAssertEqual(TIFFPicture(writer.file, page: 0)?.hasAlpha, true)
            writer.fields[284] = [2]
            writer.cells = color.map { [$0] }
            XCTAssertEqual(pixels(writer.file), [200, 100, 50, 255])
        }
        var several = TIFFWriter(1, 1, samples: 5, photometric: 2, cells: [color + [9]])
        XCTAssertEqual(pixels(several.file), [200, 100, 50, 255])
        several.fields[338] = [2, 0]
        XCTAssertEqual(pixels(several.file), [100, 50, 25, 128])
        several.fields[338] = [2]
        XCTAssertNil(pixels(several.file))
        XCTAssertEqual(pixels(TIFFWriter(1, 1, samples: 4, photometric: 5, cells: [[255, 0, 128, 51]]).file), [0, 204, 102, 255])
    }

    func testEveryFactOfAPictureReachesTheApp() throws {
        var turned = TIFFWriter(3, 2, cells: [[1, 2, 3, 4, 5, 6]])
        turned.fields.merge([266: [2], 274: [6], 282: [200, 1], 283: [100, 1]]) { $1 }
        var clear = TIFFWriter(1, 1, samples: 4, photometric: 2, cells: [[200, 100, 50, 128]])
        clear.fields[338] = [2]
        let file = TIFFWriter.file([turned, clear]), first = try XCTUnwrap(TIFFPicture(file, page: 0)), second = try XCTUnwrap(TIFFPicture(file, page: 1))
        XCTAssertEqual([first.width, first.height, first.orientation, first.pageCount, first.bufferBytes], [3, 2, 6, 2, 390])
        XCTAssertEqual([second.width, second.height, second.orientation, second.pageCount, second.bufferBytes], [1, 1, 1, 2, 128])
        XCTAssertEqual([first.hasAlpha, second.hasAlpha], [false, true])
        XCTAssertEqual(first.correctedSize?.width, 2.25)
        XCTAssertEqual(first.correctedSize?.height, 3)
        XCTAssertNil(second.correctedSize)
        XCTAssertEqual(second.premultipliedBGRA(width: 1, height: 1, isTurned: false, isCancelled: { false }, jpeg: { _, _, _ in nil }), [25, 50, 100, 128])
        for page in [-1, 2, 4096] { XCTAssertNil(TIFFPicture(file, page: page), "\(page)") }
        XCTAssertNil(TIFFPicture(Array(file.prefix(100)), page: 0))
    }

    func testThePictureHasTheAskedSizeAndTurn() {
        var writer = TIFFWriter(3, 2, cells: [[10, 20, 30, 40, 50, 60]])
        writer.fields[274] = [6]
        XCTAssertEqual(reds(writer.file), [10, 20, 30, 40, 50, 60])
        XCTAssertEqual(pixels(writer.file, isTurned: true).map { pixels in stride(from: 0, to: 24, by: 4).map { pixels[$0] } }, [40, 10, 50, 20, 60, 30])
        XCTAssertEqual(pixels(writer.file, width: 1, height: 2).map { [$0[0], $0[4]] }, [20, 50])
        for (width, height) in [(0, 2), (3, 0), (4, 2), (3, 65537), (65536, 65536)] { XCTAssertNil(pixels(writer.file, width: width, height: height), "\(width)x\(height)") }
    }

    func testEmbeddedProfilesReachTheReaderInTIFFAndPhotoshop() throws {
        var profile = [UInt8](repeating: 0, count: 160)
        let parts: [(Int, [UInt8])] = [(3, [160]), (16, Array("GRAYXYZ ".utf8)), (36, Array("acsp".utf8)), (131, [1]), (132, Array("kTRC".utf8)),
                                       (139, [144]), (143, [14]), (144, Array("curv".utf8)), (155, [1, 1])]
        for (place, bytes) in parts { profile.replaceSubrange(place ..< place + bytes.count, with: bytes) }
        let levels: [UInt8] = [0, 46, 128, 255]
        let untagged: [UInt8] = [0, 46, 128, 255], linear: [UInt8] = [0, 118, 188, 255]
        for (embedded, expected) in [([], untagged), (profile, linear), (Array(profile.dropLast()), untagged)] {
            var tiff = TIFFWriter(4, 1, samples: 1, photometric: 1, cells: [levels])
            if !embedded.isEmpty { tiff.fields[34675] = embedded.map(Int.init) }
            let photoshop = PhotoshopWriter(height: 1, mode: 1, planes: [levels], resources: [(1039, embedded)])
            let picture = try XCTUnwrap(PhotoshopPicture(photoshop.file)), wanted: [UInt8] = expected.flatMap { [$0, $0, $0, 255] }
            XCTAssertEqual(pixels(tiff.file), wanted)
            XCTAssertEqual(picture.premultipliedBGRA(width: 4, height: 1, isTurned: false, isCancelled: { false }), wanted)
        }
    }

    func testDeflateRowsStayUntilTheDamage() {
        let stored: [UInt8] = [0x78, 0x01, 0, 4, 0, 0xfb, 0xff, 1, 2, 3, 4]
        XCTAssertEqual(reds(TIFFWriter(2, 2, compression: 8, cells: [stored]).file), [1, 2, 3, 4])
        XCTAssertEqual(reds(TIFFWriter(2, 1, compression: 8, cells: [stored]).file), [1, 2])
        XCTAssertEqual(reds(TIFFWriter(2, 3, compression: 8, cells: [stored + [7]]).file), [1, 2, 3, 4, 0, 0])
    }

    func testJPEGStripsGetTheirTablesAndColors() {
        let frame: [UInt8] = [0xff, 0xc0, 0, 17, 8, 0, 2, 0, 2, 3, 1, 0x11, 0, 2, 0x11, 0, 3, 0x11, 0, 0xff, 0xda, 0, 2, 0xff, 0xd9], table: [UInt8] = [0xff, 0xfe, 0, 3, 7], black: [UInt8] = [0, 0, 0, 255]
        for (photometric, transform) in [(2, 0), (6, 1)] as [(Int, UInt8)] {
            var writer = TIFFWriter(2, 5, samples: 3, photometric: photometric, compression: 7, rows: 2, cells: [[0xff, 0xd8] + frame, [0xff, 0xd8] + frame, []]), seen: [[UInt8]] = []
            writer.fields[347] = [0xff, 0xd8] + table.map(Int.init) + [0xff, 0xd9]
            let found = pixels(writer.file) { strip, width, height in
                seen.append(strip)
                return [UInt8](repeating: 40, count: width * height * 4)
            }
            XCTAssertEqual(found, Array((repeatElement([40, 40, 40, 255], count: 8) + [black, black]).joined()))
            XCTAssertEqual(seen.count, 2)
            XCTAssertEqual(seen.first, [0xff, 0xd8, 0xff, 0xee, 0, 14, 0x41, 0x64, 0x6f, 0x62, 0x65, 0, 100, 0, 0, 0, 0, transform] + table + frame)
            writer.fields[256] = [3]
            XCTAssertEqual(pixels(writer.file) { _, _, _ in
                XCTFail("a strip of another width")
                return nil
            }, Array(repeatElement(black, count: 15).joined()))
        }
        XCTAssertNil(pixels(TIFFWriter(2, 2, samples: 4, photometric: 5, compression: 7, cells: [frame]).file))
    }

    func testCancellationIsAskedInsideAStrip() throws {
        let clear = (0 ..< 1 << 15).flatMap { _ in [0x80, 0x40, 0x20, 0x10, 0x08, 0x04, 0x02, 0x01, 0x00] as [UInt8] }
        let picture = try XCTUnwrap(TIFFPicture(TIFFWriter(8, 1, compression: 5, cells: [clear]).file, page: 0))
        for last in [1, 2, 4] {
            var calls = 0
            XCTAssertNil(picture.premultipliedBGRA(width: 1, height: 1, isTurned: false, isCancelled: {
                calls += 1
                return calls >= last
            }, jpeg: { _, _, _ in nil }), "\(last)")
        }
    }

    func testChangedFilesNeverStopTheReader() {
        let random = makeDamageTestRandom(seed: 11)
        var decoded = 0
        let files = TIFFSample.pictures.map(\.file) + TIFFSample.faxes.map(\.1)
        for _ in 0 ..< 3000 {
            var file = files[random(files.count)]
            for _ in 0 ... random(4) { file[random(2) == 0 ? random(file.count) : max(0, file.count - 1 - random(220))] = [0, 1, 0x7f, 0x80, 0xff, UInt8(random(256))][random(6)] }
            if random(8) == 0 { file.removeLast(random(file.count)) }
            guard let picture = TIFFPicture(file, page: random(2)), picture.width * picture.height <= 1 << 14 else { continue }
            let width = 1 + random(picture.width), height = 1 + random(picture.height)
            guard let pixels = picture.premultipliedBGRA(width: width, height: height, isTurned: true, isCancelled: { false }, jpeg: { _, _, _ in nil }) else { continue }
            XCTAssertEqual(pixels.count, width * height * 4)
            decoded += 1
        }
        XCTAssertGreaterThan(decoded, 500)
    }
}

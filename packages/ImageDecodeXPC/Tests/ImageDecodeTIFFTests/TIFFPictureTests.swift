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

    func testBridgePassesFactsAndCallbacks() throws {
        var turned = TIFFWriter(3, 2, cells: [[1, 2, 3, 4, 5, 6]])
        turned.fields.merge([266: [2], 274: [6], 282: [200, 1], 283: [100, 1]]) { $1 }
        var clear = TIFFWriter(1, 1, samples: 4, photometric: 2, cells: [[200, 100, 50, 128]])
        clear.fields[338] = [2]
        let file = TIFFWriter.file([turned, clear])
        let first = try XCTUnwrap(TIFFPicture(file, page: 0)), second = try XCTUnwrap(TIFFPicture(file, page: 1))
        XCTAssertEqual([first.pageCount, second.pageCount], [2, 2])
        XCTAssertEqual([first.hasAlpha, second.hasAlpha], [false, true])
        XCTAssertEqual(first.correctedSize?.width, 2.25)
        XCTAssertEqual(second.premultipliedBGRA(width: 1, height: 1, isTurned: false, isCancelled: { false }, jpeg: { _, _, _ in nil }), [25, 50, 100, 128])
        XCTAssertNil(TIFFPicture(file, page: -1))
        XCTAssertNil(second.premultipliedBGRA(width: 1, height: 1, isTurned: false, isCancelled: { true }, jpeg: { _, _, _ in nil }))
        let frame: [UInt8] = [0xff, 0xc0, 0, 17, 8, 0, 2, 0, 2, 3, 1, 0x11, 0, 2, 0x11, 0, 3, 0x11, 0, 0xff, 0xda, 0, 2, 0xff, 0xd9]
        var seen = 0
        let jpegPixels = pixels(TIFFWriter(2, 2, samples: 3, photometric: 2, compression: 7, cells: [[0xff, 0xd8] + frame]).file) { _, width, height in
            seen += 1
            return [UInt8](repeating: 40, count: width * height * 4)
        }
        XCTAssertEqual(seen, 1)
        XCTAssertEqual(jpegPixels, Array(repeatElement([40, 40, 40, 255], count: 4).joined()))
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

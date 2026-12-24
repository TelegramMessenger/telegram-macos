import Foundation
import XCTest
import ImageDecodeCore
import ImageDecodeValidation
import ImageDecodeWebP

final class ImageDecodeCoreTests: XCTestCase {
    func testOutputAllocationIncludesOnlyRequiredPadding() {
        let bytes = ImageDecodeOutputBudget.allocationBytes
        XCTAssertEqual(bytes(128, 1, 16384), 16384)
        XCTAssertEqual(bytes(128, 129, 16384), 32768)
        XCTAssertEqual(bytes(128, 129, 1), 16512)
        let limit = ImageDecodeLimits.maximumOutputBytes
        XCTAssertEqual(bytes(8192, 8192, 4096), limit)
        XCTAssertNil(bytes(8192, 8192, 4097))
        XCTAssertNil(bytes(.max, 2, 1))
        XCTAssertNil(bytes(1, .max, 1))
        XCTAssertNil(bytes(1, 1, .max))
        XCTAssertNil(bytes(1, 1, 0))
        XCTAssertNil(bytes(0, 1, 1))
        XCTAssertNil(bytes(1, -1, 1))
    }

    private static let still = "UklGRjYAAABXRUJQVlA4TCkAAAAvAkAAEC8gEEjaH3qN+RcQFPk/moCg6LrlAvilbCkIBMgQLZZE9D9yAAA="
    private static let animated = "UklGRrYAAABXRUJQVlA4WAoAAAASAAAAAwAAAQAAQU5JTQYAAAD/////AABBTk1GKAAAAAAAAAAAAAMAAAEAACgAAAJWUDhMDwAAAC8DQAAABxD9j/4HIqL/AQBBTk1GKgAAAAEAAAAAAAEAAAEAAHgAAABWUDhMEQAAAC8BQAAQDxAx//MfjBGI6H8IAEFOTUYoAAAAAAAAAAAAAwAAAQAAUAAAAFZQOEwPAAAALwNAAAAH0P+I/gciov8BAA=="
    private static let huffmanExpansion = "UklGRhwAAABXRUJQVlA4TA8AAAAvH8AHAISedyD6HwAAAAAA"

    private let red: [UInt8] = [0, 0, 255, 255]
    private let green: [UInt8] = [0, 255, 0, 255]
    private let blue: [UInt8] = [255, 0, 0, 255]

    private func fixture(_ base64: String) throws -> Data {
        return try XCTUnwrap(Data(base64Encoded: base64))
    }

    private func source(_ data: Data) throws -> ImageDecodeWebPSource? {
        return try ImageDecodeWebPSource(data: data, workingSet: ImageDecodeWorkingSet())
    }

    private func frame(_ source: ImageDecodeWebPSource, _ index: Int) throws -> [UInt8]? {
        return try source.premultipliedBGRA(at: index, workingSet: ImageDecodeWorkingSet())
    }

    func testStillWebPHasExactPremultipliedPixels() throws {
        let source = try XCTUnwrap(self.source(fixture(Self.still)))
        XCTAssertEqual([source.width, source.height, source.frameCount], [3, 2, 1])
        let expected: [UInt8] = [red, green, blue, [255, 255, 255, 255], [0, 0, 128, 128], [0, 0, 0, 0]].flatMap { $0 }
        XCTAssertEqual(try frame(source, 0), expected)
        XCTAssertEqual(try frame(source, 0), expected)
    }

    func testAnimatedWebPComposesFramesInAnyOrder() throws {
        let source = try XCTUnwrap(self.source(fixture(Self.animated)))
        XCTAssertEqual([source.width, source.height, source.frameCount], [4, 2, 3])
        XCTAssertEqual((0 ..< 3).map { source.duration(at: $0) }, [0.04, 0.12, 0.08])
        let frames = [
            Array(repeating: red, count: 8).flatMap { $0 },
            Array(repeating: red, count: 7).flatMap { $0 } + blue,
            Array(repeating: green, count: 8).flatMap { $0 },
        ]
        for index in [0, 1, 2, 1, 0, 2] { XCTAssertEqual(try frame(source, index), frames[index]) }
    }

    func testFrameOutsideTheAnimationIsRejected() throws {
        let source = try XCTUnwrap(self.source(fixture(Self.animated)))
        for index in [-1, 3, ImageDecodeLimits.maximumFrames, Int.max] {
            XCTAssertNil(try frame(source, index))
            XCTAssertNil(source.duration(at: index))
        }
        XCTAssertFalse(ImageDecodeLimits.validFrame(0, count: 0))
        XCTAssertTrue(ImageDecodeLimits.validFrame(4095, count: 4096))
        XCTAssertFalse(ImageDecodeLimits.validFrame(0, count: 4097))
    }

    func testTruncatedWebPIsRejected() throws {
        for data in [try fixture(Self.still), try fixture(Self.animated)] {
            for count in 0 ..< data.count { XCTAssertNil(try source(data.prefix(count)), "\(count) bytes") }
        }
    }

    func testOversizedCanvasAndInputAreRejected() throws {
        let animated = try fixture(Self.animated)
        for (side, accepted) in [(8192, true), (8193, false), (16385, false), (1 << 24, false)] {
            var data = animated
            for byte in 0 ..< 3 { data[24 + byte] = UInt8(((side - 1) >> (byte * 8)) & 255) }
            XCTAssertEqual(try source(data) != nil, accepted, "\(side)")
        }
        XCTAssertNil(try source(Data(count: ImageDecodeLimits.maximumInputBytes + 1)))
    }

    func testHuffmanTablesCannotExceedTheNativeAllocationLimit() throws {
        let source = try XCTUnwrap(self.source(fixture(Self.huffmanExpansion)))
        XCTAssertEqual([source.width, source.height], [32, 32])
        XCTAssertNil(try frame(source, 0))
        XCTAssertTrue(source.allocationLimitExceeded)
    }

    func testDecodingReservesTheWorkingSetFirst() throws {
        let data = try fixture(Self.still)
        XCTAssertThrowsError(try ImageDecodeWebPSource(data: data, workingSet: ImageDecodeWorkingSet(maximumBytes: data.count)))
        let source = try XCTUnwrap(self.source(data))
        XCTAssertThrowsError(try source.premultipliedBGRA(at: 0, workingSet: ImageDecodeWorkingSet(maximumBytes: 239)))
        XCTAssertNotNil(try source.premultipliedBGRA(at: 0, workingSet: ImageDecodeWorkingSet(maximumBytes: 240)))
    }

    func testPluginFormatsAcceptOnlyTheirOwnBoundedData() {
        let png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), jpeg = Data([0xff, 0xd8, 0xff])
        XCTAssertTrue(ImageDecodeFormat.pluginPNG.permitsPluginImageData(png))
        XCTAssertTrue(ImageDecodeFormat.pluginJPEG.permitsPluginImageData(jpeg))
        XCTAssertFalse(ImageDecodeFormat.pluginPNG.permitsPluginImageData(jpeg))
        XCTAssertFalse(ImageDecodeFormat.pluginJPEG.permitsPluginImageData(png))
        XCTAssertFalse(ImageDecodeFormat.webP.permitsPluginImageData(png))
        XCTAssertFalse(ImageDecodeFormat.pluginPNG.permitsPluginImageData(png + Data(count: ImageDecodeLimits.maximumPluginImageBytes)))
    }

    func testReplyPixelsNeedExactGeometry() {
        func valid(_ width: Int, _ height: Int, _ rowBytes: Int, _ byteCount: Int, bytesPerPixel: Int = 4, maximum: Int = 8192) -> Bool {
            return ImageDecodeLimits.validPixels(width: width, height: height, bytesPerPixel: bytesPerPixel, rowBytes: rowBytes, byteCount: byteCount, maximumPixelSize: maximum)
        }
        XCTAssertTrue(valid(3, 2, 12, 24))
        XCTAssertTrue(valid(3, 2, 64, 128))
        XCTAssertTrue(valid(3, 2, 64, 128, bytesPerPixel: 8))
        XCTAssertFalse(valid(3, 2, 64, 64 + 12), "short final row")
        XCTAssertFalse(valid(3, 2, 64, 129))
        XCTAssertFalse(valid(3, 2, 8, 16))
        XCTAssertFalse(valid(3, 2, 14, 28))
        XCTAssertFalse(valid(3, 2, 12 + 4100, (12 + 4100) * 2))
        XCTAssertFalse(valid(3, 2, 9, 18, bytesPerPixel: 3))
        XCTAssertFalse(valid(8193, 1, 32772, 32772))
        XCTAssertFalse(valid(3, 2, 12, 24, maximum: 2))
        XCTAssertFalse(valid(0, 2, 12, 24))
        XCTAssertFalse(valid(-3, -2, 12, 24))
        XCTAssertFalse(valid(Int.max, Int.max, Int.max, 24))
        XCTAssertFalse(valid(3, 2, Int.max, 24))
        XCTAssertFalse(valid(8192, 8192, 32768, 32768 * 8192))
    }
}

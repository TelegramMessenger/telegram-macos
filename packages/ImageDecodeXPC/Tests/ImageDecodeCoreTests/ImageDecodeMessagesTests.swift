import Foundation
import XCTest
import ImageDecodeCore
import ImageDecodeValidation

final class ImageDecodeMessagesTests: XCTestCase {
    private static let stillWebP = "UklGRjYAAABXRUJQVlA4TCkAAAAvAkAAEC8gEEjaH3qN+RcQFPk/moCg6LrlAvilbCkIBMgQLZZE9D9yAAA="
    private static let animatedWebP = "UklGRrYAAABXRUJQVlA4WAoAAAASAAAAAwAAAQAAQU5JTQYAAAD/////AABBTk1GKAAAAAAAAAAAAAMAAAEAACgAAAJWUDhMDwAAAC8DQAAABxD9j/4HIqL/AQBBTk1GKgAAAAEAAAAAAAEAAAEAAHgAAABWUDhMEQAAAC8BQAAQDxAx//MfjBGI6H8IAEFOTUYoAAAAAAAAAAAAAwAAAQAAUAAAAFZQOEwPAAAALwNAAAAH0P+I/gciov8BAA=="
    private static let smallJPEG = "/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAACAAMDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAb/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFQEBAQAAAAAAAAAAAAAAAAAAAAX/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCdABmX/9k="

    private func fixture(_ base64: String) throws -> Data {
        try XCTUnwrap(Data(base64Encoded: base64))
    }

    private func jpegWithEXIFOrientation(_ orientation: UInt16) throws -> Data {
        let base = try fixture(Self.smallJPEG)
        var tiff = Data([0x45, 0x78, 0x69, 0x66, 0x00, 0x00, 0x4d, 0x4d, 0x00, 0x2a, 0x00, 0x00, 0x00, 0x08])
        tiff.append(contentsOf: [0x00, 0x01, 0x01, 0x12, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01])
        tiff.append(contentsOf: [UInt8(orientation >> 8), UInt8(orientation & 255), 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        let segmentLength = tiff.count + 2
        var result = Data([0xff, 0xd8, 0xff, 0xe1, UInt8(segmentLength >> 8), UInt8(segmentLength & 255)])
        result.append(tiff)
        result.append(base.dropFirst(2))
        return result
    }

    func testDecodedWebPFixturesAndJPEGProbeRoundTripThroughReplyHeader() throws {
        let stillData = try fixture(Self.stillWebP)
        let stillSource = try XCTUnwrap(ImageDecodeWebPSource(data: stillData, workingSet: ImageDecodeWorkingSet()))
        let stillMeta = try XCTUnwrap(ImageDecodeProbeMetadata(width: stillSource.width, height: stillSource.height, frameCount: stillSource.frameCount, orientation: 1, typeIdentifier: "org.webmproject.webp"))
        let stillPixels = Data(try XCTUnwrap(stillSource.premultipliedBGRA(at: 0, workingSet: ImageDecodeWorkingSet())))
        let stillRowBytes = stillSource.width * 4
        let stillOptions = ImageDecodeRequestOptions(maxPixelSize: 16, frameIndex: 0, format: .webP)
        let stillRaster = try XCTUnwrap(ImageDecodeRasterReply(metadata: stillMeta, pixelWidth: stillSource.width, pixelHeight: stillSource.height, rowBytes: stillRowBytes, pixelFormat: .bgra8888, pixels: stillPixels, maximumPixelSize: 16))
        let encodedStill = try XCTUnwrap(ImageDecodeWire.encodeReplyHeader(.raster(stillRaster), operation: .decode, id: 1))
        XCTAssertEqual(ImageDecodeWire.decodeReplyHeader(encodedStill.header, pixels: encodedStill.pixels, for: stillOptions, inputLength: stillData.count, id: 1), .raster(stillRaster))

        let animatedData = try fixture(Self.animatedWebP)
        let animSource = try XCTUnwrap(ImageDecodeWebPSource(data: animatedData, workingSet: ImageDecodeWorkingSet()))
        XCTAssertEqual(animSource.frameCount, 3)
        let animMeta = try XCTUnwrap(ImageDecodeProbeMetadata(width: animSource.width, height: animSource.height, frameCount: animSource.frameCount, orientation: 1, typeIdentifier: "org.webmproject.webp"))
        for frame in 0 ..< animSource.frameCount {
            let pixels = Data(try XCTUnwrap(animSource.premultipliedBGRA(at: frame, workingSet: ImageDecodeWorkingSet())))
            let options = ImageDecodeRequestOptions(maxPixelSize: 16, frameIndex: frame, format: .webP)
            let raster = try XCTUnwrap(ImageDecodeRasterReply(metadata: animMeta, pixelWidth: animSource.width, pixelHeight: animSource.height, rowBytes: animSource.width * 4, pixelFormat: .bgra8888, pixels: pixels, maximumPixelSize: 16))
            let encoded = try XCTUnwrap(ImageDecodeWire.encodeReplyHeader(.raster(raster), operation: .decode, id: UInt64(10 + frame)))
            XCTAssertEqual(ImageDecodeWire.decodeReplyHeader(encoded.header, pixels: encoded.pixels, for: options, inputLength: animatedData.count, id: UInt64(10 + frame)), .raster(raster))
        }

        let jpegData = try jpegWithEXIFOrientation(6)
        let probe = try XCTUnwrap(ImageDecodeJPEGProbe(data: jpegData, allowPartial: false))
        XCTAssertEqual([probe.width, probe.height, probe.orientation], [3, 2, 6])
        let jpegMeta = try XCTUnwrap(ImageDecodeProbeMetadata(width: probe.width, height: probe.height, frameCount: 1, orientation: probe.orientation, typeIdentifier: "public.jpeg", properties: ["Orientation": .int(Int64(probe.orientation))]))
        let jpegOptions = ImageDecodeRequestOptions(maxPixelSize: 16, frameIndex: 0, probeOnly: true, format: .pluginJPEG, restrictImageFormats: true)
        let encodedJPEG = try XCTUnwrap(ImageDecodeWire.encodeReplyHeader(.probe(jpegMeta), operation: .probe, id: 20))
        XCTAssertEqual(ImageDecodeWire.decodeReplyHeader(encodedJPEG.header, pixels: nil, for: jpegOptions, inputLength: jpegData.count, id: 20), .probe(jpegMeta))

        for prefixCount in 0 ..< jpegData.count {
            XCTAssertNil(ImageDecodeJPEGProbe(data: jpegData.prefix(prefixCount), allowPartial: false), "prefix \(prefixCount)")
        }
        let partial = try XCTUnwrap(ImageDecodeJPEGProbe(data: jpegData.prefix(jpegData.count - 2), allowPartial: true))
        XCTAssertEqual([partial.width, partial.height], [3, 2])

        let stickerSVG = try XCTUnwrap(ImageDecodeCoreDecoder.stickerThumbnailSVG(data: Data([10, 138, 199, 50]), width: 64, height: 64, stickerSide: 128))
        XCTAssertTrue(ImageDecodeCoreDecoder.validSVGText(stickerSVG))
        XCTAssertNil(ImageDecodeCoreDecoder.stickerThumbnailSVG(data: Data(), width: 64, height: 64, stickerSide: 128))
        XCTAssertFalse(ImageDecodeCoreDecoder.validSVGText(Data("<!DOCTYPE svg><svg/>".utf8)))
        XCTAssertTrue(ImageDecodeCoreDecoder.validPreparedSVG(Data([8, 0, 0, 0, 8, 0, 0, 0, 3])))
        XCTAssertFalse(ImageDecodeCoreDecoder.validPreparedSVG(Data([8, 0, 0, 0, 8, 0, 0, 0, 6])))
        XCTAssertEqual(ImageDecodeCoreDecoder.outputBytes(width: 100, height: 50, maximum: 50, bytesPerPixel: 4) { (($0 * $1) + 63) & ~63 }, 256 * 25 * 2)
    }
}

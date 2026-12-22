import Foundation
import XCTest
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

    func testZeroCopyHeaderAndFramedRequestRoundTripAndRejectMismatches() throws {
        let jpegData = try jpegWithEXIFOrientation(6)
        let probeOptions = ImageDecodeRequestOptions(maxPixelSize: 64, frameIndex: 0, probeOnly: true, format: .pluginJPEG, restrictImageFormats: true)
        let header = try XCTUnwrap(ImageDecodeWire.encodeRequestHeader(probeOptions, inputLength: jpegData.count, id: 17))
        let decodedHeader = try XCTUnwrap(ImageDecodeWire.decodeRequestHeader(header, inputLength: jpegData.count))
        XCTAssertEqual(decodedHeader.id, 17)
        XCTAssertEqual(decodedHeader.options, probeOptions)
        XCTAssertNil(ImageDecodeWire.decodeRequestHeader(header, inputLength: jpegData.count + 1))
        XCTAssertNil(ImageDecodeWire.decodeRequestHeader(header, inputLength: 0))
        XCTAssertLessThan(header.count, 100)

        for count in 0 ..< header.count {
            XCTAssertNil(ImageDecodeWire.decodeRequestHeader(header.prefix(count), inputLength: jpegData.count), "truncated header \(count)")
        }
        var badMagic = header; badMagic[0] ^= 1
        XCTAssertNil(ImageDecodeWire.decodeRequestHeader(badMagic, inputLength: jpegData.count))
        var badVersion = header; badVersion[4] = 2
        XCTAssertNil(ImageDecodeWire.decodeRequestHeader(badVersion, inputLength: jpegData.count))

        let slot = try XCTUnwrap(ImageDecodeSVGSlotPayload(width: 2, height: 2, pattern: true, pixels: Data(repeating: 9, count: 16)))
        let svgOptions = ImageDecodeRequestOptions(maxPixelSize: 64, frameIndex: 1, thumbnail: false, transform: true, format: .svgNano, width: 32, height: 24, stickerSide: 128, scale: 2, backgroundRGBA: [0.1, 0.2, 0.3, 1], foregroundRGBA: [1, 0, 0, 1], opaque: true, svgSlots: [slot], displayColorSpaceProfile: Data([1, 2, 3, 4]), restrictImageFormats: true)
        let request = try XCTUnwrap(ImageDecodeRequest(data: Data("<svg/>".utf8), options: svgOptions))
        let packet = try XCTUnwrap(ImageDecodeWire.encodeRequest(request, id: 42))
        XCTAssertEqual(ImageDecodeWire.decodeRequest(packet)?.request, request)
        XCTAssertEqual(ImageDecodeWire.decodeRequest(packet)?.id, 42)
        XCTAssertNil(ImageDecodeWire.decodeRequest(packet + Data([0])))
        for count in 0 ..< packet.count {
            XCTAssertNil(ImageDecodeWire.decodeRequest(packet.prefix(count)), "truncated request \(count)")
        }
        XCTAssertNil(ImageDecodeWire.decodeReply(ImageDecodeWire.encodeRejected(operation: .probe, id: 17), for: probeOptions, inputLength: jpegData.count, id: 17))
    }

    func testZeroCopyReplyHeaderRoundTripsFixturesAndRejectsMismatchedPixels() throws {
        let stillData = try fixture(Self.stillWebP)
        let animatedData = try fixture(Self.animatedWebP)
        let jpegData = try jpegWithEXIFOrientation(6)

        let stillOptions = ImageDecodeRequestOptions(maxPixelSize: 16, frameIndex: 0, format: .webP)
        let stillMeta = try XCTUnwrap(ImageDecodeProbeMetadata(width: 3, height: 2, frameCount: 1, orientation: 1, typeIdentifier: "org.webmproject.webp", properties: ["PixelWidth": .int(3), "PixelHeight": .int(2)]))
        let stillPixels = Data(repeating: 0x33, count: 64 * 2)
        let stillRaster = try XCTUnwrap(ImageDecodeRasterReply(metadata: stillMeta, pixelWidth: 3, pixelHeight: 2, rowBytes: 64, pixelFormat: .bgra8888, opaque: false, pixels: stillPixels, maximumPixelSize: 16))
        let encodedStill = try XCTUnwrap(ImageDecodeWire.encodeReplyHeader(.raster(stillRaster), operation: .decode, id: 1))
        XCTAssertLessThan(encodedStill.header.count, 160)
        XCTAssertEqual(encodedStill.pixels, stillPixels)
        XCTAssertEqual(ImageDecodeWire.decodeReplyHeader(encodedStill.header, pixels: encodedStill.pixels, for: stillOptions, inputLength: stillData.count, id: 1), .raster(stillRaster))
        XCTAssertNil(ImageDecodeWire.decodeReplyHeader(encodedStill.header, pixels: Data(count: stillPixels.count - 1), for: stillOptions, inputLength: stillData.count, id: 1))
        XCTAssertNil(ImageDecodeWire.decodeReplyHeader(encodedStill.header, pixels: nil, for: stillOptions, inputLength: stillData.count, id: 1))
        for count in 0 ..< encodedStill.header.count {
            XCTAssertNil(ImageDecodeWire.decodeReplyHeader(encodedStill.header.prefix(count), pixels: encodedStill.pixels, for: stillOptions, inputLength: stillData.count, id: 1))
        }

        let animMeta = try XCTUnwrap(ImageDecodeProbeMetadata(width: 4, height: 2, frameCount: 3, orientation: 1, typeIdentifier: "org.webmproject.webp", properties: ["duration": .double(0.1)]))
        for frame in 0 ..< 3 {
            let options = ImageDecodeRequestOptions(maxPixelSize: 16, frameIndex: frame, format: .webP)
            let framePixels = Data(repeating: UInt8(frame + 1), count: 64 * 2)
            let raster = try XCTUnwrap(ImageDecodeRasterReply(metadata: animMeta, pixelWidth: 4, pixelHeight: 2, rowBytes: 64, pixelFormat: .bgra8888, pixels: framePixels, maximumPixelSize: 16))
            let encoded = try XCTUnwrap(ImageDecodeWire.encodeReplyHeader(.raster(raster), operation: .decode, id: UInt64(10 + frame)))
            XCTAssertEqual(ImageDecodeWire.decodeReplyHeader(encoded.header, pixels: encoded.pixels, for: options, inputLength: animatedData.count, id: UInt64(10 + frame)), .raster(raster))
            let framed = try XCTUnwrap(ImageDecodeWire.encodeReply(.raster(raster), operation: .decode, id: UInt64(10 + frame)))
            XCTAssertEqual(ImageDecodeWire.decodeReply(framed, for: options, inputLength: animatedData.count, id: UInt64(10 + frame)), .raster(raster))
        }

        let jpegProbeOptions = ImageDecodeRequestOptions(maxPixelSize: 16, frameIndex: 0, probeOnly: true, format: .pluginJPEG, restrictImageFormats: true)
        let jpegMeta = try XCTUnwrap(ImageDecodeProbeMetadata(width: 3, height: 2, frameCount: 1, orientation: 6, typeIdentifier: "public.jpeg", properties: ["Orientation": .int(6)]))
        let encodedProbe = try XCTUnwrap(ImageDecodeWire.encodeReplyHeader(.probe(jpegMeta), operation: .probe, id: 20))
        XCTAssertNil(encodedProbe.pixels)
        XCTAssertEqual(ImageDecodeWire.decodeReplyHeader(encodedProbe.header, pixels: nil, for: jpegProbeOptions, inputLength: jpegData.count, id: 20), .probe(jpegMeta))
        XCTAssertNil(ImageDecodeWire.decodeReplyHeader(encodedProbe.header, pixels: Data([1]), for: jpegProbeOptions, inputLength: jpegData.count, id: 20))

        let busyEncoded = try XCTUnwrap(ImageDecodeWire.encodeReplyHeader(.busy, operation: .decode, id: 21))
        XCTAssertEqual(ImageDecodeWire.decodeReplyHeader(busyEncoded.header, pixels: nil, for: stillOptions, inputLength: stillData.count, id: 21), .busy)
        XCTAssertNil(ImageDecodeWire.decodeReplyHeader(busyEncoded.header, pixels: Data([1]), for: stillOptions, inputLength: stillData.count, id: 21))
    }

    func testReplyValidationRejectsOversizedDimensionsShortFinalRowAndMismatchedFlags() throws {
        let stillData = try fixture(Self.stillWebP)
        let decodeOptions = ImageDecodeRequestOptions(maxPixelSize: 4)
        let probeOptions = ImageDecodeRequestOptions(maxPixelSize: 4, probeOnly: true)
        let metadata = try XCTUnwrap(ImageDecodeProbeMetadata(width: 4, height: 2, frameCount: 1, orientation: 1, typeIdentifier: "org.webmproject.webp", properties: ["PixelWidth": .int(999), "duration": .double(0.5)]))
        XCTAssertEqual(metadata.properties["PixelWidth"], .int(4))

        let validRaster = try XCTUnwrap(ImageDecodeRasterReply(metadata: metadata, pixelWidth: 4, pixelHeight: 2, rowBytes: 64, pixelFormat: .bgra8888, opaque: false, pixels: Data(count: 128), maximumPixelSize: 4))
        let encodedRaster = try XCTUnwrap(ImageDecodeWire.encodeReply(.raster(validRaster), operation: .decode, id: 9))
        XCTAssertNotNil(ImageDecodeWire.decodeReply(encodedRaster, for: decodeOptions, inputLength: stillData.count, id: 9))
        XCTAssertNil(ImageDecodeWire.decodeReply(encodedRaster, for: decodeOptions, inputLength: stillData.count, id: 10))
        XCTAssertNil(ImageDecodeWire.decodeReply(encodedRaster, for: probeOptions, inputLength: stillData.count, id: 9))
        for count in 0 ..< encodedRaster.count {
            XCTAssertNil(ImageDecodeWire.decodeReply(encodedRaster.prefix(count), for: decodeOptions, inputLength: stillData.count, id: 9), "truncated reply \(count)")
        }

        let probeReplyPacket = try XCTUnwrap(ImageDecodeWire.encodeReply(.probe(metadata), operation: .probe, id: 9))
        XCTAssertNotNil(ImageDecodeWire.decodeReply(probeReplyPacket, for: probeOptions, inputLength: stillData.count, id: 9))
        XCTAssertNil(ImageDecodeWire.decodeReply(probeReplyPacket, for: decodeOptions, inputLength: stillData.count, id: 9))

        let oversizedRaster = try XCTUnwrap(ImageDecodeRasterReply(metadata: metadata, pixelWidth: 5, pixelHeight: 2, rowBytes: 64, pixelFormat: .bgra8888, opaque: false, pixels: Data(count: 128), maximumPixelSize: 8))
        let oversizedPacket = try XCTUnwrap(ImageDecodeWire.encodeReply(.raster(oversizedRaster), operation: .decode, id: 9))
        XCTAssertNil(ImageDecodeWire.decodeReply(oversizedPacket, for: decodeOptions, inputLength: stillData.count, id: 9))

        XCTAssertNil(ImageDecodeRasterReply(metadata: metadata, pixelWidth: 3, pixelHeight: 2, rowBytes: 64, pixelFormat: .bgra8888, pixels: Data(count: 64 + 12)))
        XCTAssertNil(ImageDecodeRasterReply(metadata: metadata, pixelWidth: 3, pixelHeight: 2, rowBytes: 14, pixelFormat: .bgra8888, pixels: Data(count: 28)))
        XCTAssertNil(ImageDecodeRasterReply(metadata: metadata, pixelWidth: 8192, pixelHeight: 8192, rowBytes: 32768, pixelFormat: .bgra8888, hasSurface: true))
        XCTAssertFalse(ImageDecodeLimits.validSurfaceGeometry(width: 4, height: 2, rowBytes: 16, allocationSize: 31))
        XCTAssertFalse(ImageDecodeLimits.validPixels(width: Int.max, height: 2, rowBytes: Int.max, byteCount: 64))

        let profileOptions = ImageDecodeRequestOptions(maxPixelSize: 4, displayColorSpaceProfile: Data([1, 2, 3]))
        let wrongProfileRaster = try XCTUnwrap(ImageDecodeRasterReply(metadata: metadata, pixelWidth: 4, pixelHeight: 2, rowBytes: 64, colorSpaceProfile: Data([9, 9, 9]), pixels: Data(count: 128), maximumPixelSize: 4))
        let wrongProfilePacket = try XCTUnwrap(ImageDecodeWire.encodeReply(.raster(wrongProfileRaster), operation: .decode, id: 5))
        XCTAssertNil(ImageDecodeWire.decodeReply(wrongProfilePacket, for: profileOptions, inputLength: stillData.count, id: 5))

        let gps: [String: ImageDecodePropertyValue] = ["Latitude": .double(33.4)]
        let badProperties: [String: ImageDecodePropertyValue] = ["{GPS}": .dictionary(gps), "MakerNote": .double(.nan)]
        XCTAssertNil(ImageDecodePropertyValue.filter(badProperties))
        let filtered = try XCTUnwrap(ImageDecodePropertyValue.filter(badProperties, skippingInvalidProperties: true))
        XCTAssertEqual(filtered["{GPS}"], .dictionary(gps))
        XCTAssertNil(filtered["MakerNote"])
        XCTAssertNil(ImageDecodeProbeMetadata(width: 4, height: 2, frameCount: 0))
        XCTAssertNil(ImageDecodeProbeMetadata(width: 4, height: 2, frameCount: 4097))
        XCTAssertNil(ImageDecodeProbeMetadata(width: 4, height: 2, properties: ["duration": .double(-0.1)]))
        XCTAssertNil(ImageDecodeProbeMetadata(width: 4, height: 2, properties: ["{GIF}": .dictionary(["DelayTime": .double(86401)])]))
    }
}

import XCTest
import CoreGraphics
import ImageIO
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

final class ImageDecodeDownsamplingTests: XCTestCase {
    private let width = 8064
    private let height = 6048

    private func jpeg(width: Int = 8064, height: Int = 6048) throws -> Data {
        return try autoreleasepool {
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo))
            context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.4, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let data = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            var padded = data as Data
            padded.count = max(padded.count, 8 * 1024 * 1024)
            return padded
        }
    }

    private func tenBitLosslessJPEG() -> Data {
        var data = Data([0xff, 0xd8])
        func segment(_ marker: UInt8, _ bytes: [UInt8]) {
            let length = bytes.count + 2
            data.append(contentsOf: [0xff, marker, UInt8(length >> 8), UInt8(length & 255)])
            data.append(contentsOf: bytes)
        }
        segment(0xc4, [0, 1] + Array(repeating: 0, count: 16))
        segment(0xc3, [10, UInt8(height >> 8), UInt8(height & 255), UInt8(width >> 8), UInt8(width & 255), 1, 1, 0x11, 0])
        segment(0xda, [1, 1, 0, 1, 0, 0])
        data.append(Data(count: (width * height + 7) / 8))
        data.append(contentsOf: [0xff, 0xd9])
        data.count = max(data.count, 8 * 1024 * 1024)
        return data
    }

    func testOnlyExactTIFFAndBMPTypesReceiveTheSmallParserCharge() {
        let inputBytes = 60 * 1024 * 1024
        for type: String? in [nil, "public.camera-raw-image", "com.adobe.raw-image", "public.dng", "com.canon.cr2-raw-image", "com.nikon.nef-raw-image", "com.sony.arw-raw-image", "public.jpeg", "public.png", "public.tiff.custom", "com.microsoft.bmp.custom"] {
            XCTAssertEqual(ImageDecodeWorkingSet.parserBytes(inputBytes: inputBytes, type: type), inputBytes * 8 + 65536)
        }
        for type in ["public.tiff", "com.microsoft.bmp"] {
            XCTAssertEqual(ImageDecodeWorkingSet.parserBytes(inputBytes: inputBytes, type: type), 65536)
        }
    }

    func testOrdinaryTIFFAndBMPProbesKeepTheirSmallParserCharge() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo))
        let image = try XCTUnwrap(context.makeImage())
        for type in ["public.tiff", "com.microsoft.bmp"] {
            let bytes = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, type as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            var data = bytes as Data
            data.count = 1024 * 1024
            let pressure = ImageDecodeWorkingSet()
            try pressure.reserve(ImageDecodeWorkingSet.maximumBytes - 2 * 1024 * 1024)
            let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: ImageDecodeOptions(probeOnly: true)))
            XCTAssertEqual(output.2["type"] as? String, type)
            XCTAssertEqual(output.2["width"] as? Int, 64)
            withExtendedLifetime(pressure) {}
        }
    }

    func testTIFFBasedRawProbeKeepsFullParserCharge() throws {
        var data = Data([0x49, 0x49, 0x2a, 0, 8, 0, 0, 0])
        func append16(_ value: Int) { data.append(contentsOf: [UInt8(value & 255), UInt8((value >> 8) & 255)]) }
        func append32(_ value: Int) { append16(value & 65535); append16(value >> 16) }
        let entries = [(256, 4, 1, 64), (257, 4, 1, 48), (258, 3, 1, 8), (259, 3, 1, 1), (262, 3, 1, 32803), (273, 4, 1, 256), (277, 3, 1, 1), (278, 4, 1, 48), (279, 4, 1, 3072), (33421, 3, 2, 131074), (33422, 1, 4, 33620224), (50706, 1, 4, 1025), (50707, 1, 4, 1)]
        append16(entries.count)
        for (tag, type, count, value) in entries { append16(tag); append16(type); append32(count); append32(value) }
        append32(0)
        data.count = 1024 * 1024
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "com.adobe.raw-image")
        let pressure = ImageDecodeWorkingSet()
        try pressure.reserve(ImageDecodeWorkingSet.maximumBytes - 2 * 1024 * 1024)
        let output = ImageDecodeEngine.decode(data, options: ImageDecodeOptions(probeOnly: true))
        XCTAssertEqual(output?.2["status"] as? String, "busy")
        withExtendedLifetime(pressure) {}
    }

    func testTenThousandPixelGIFThumbnailIsRejectedBeforeFullCanvasDecode() throws {
        let side = 10000
        let pixels = Data(count: side * side / 8)
        let provider = try XCTUnwrap(CGDataProvider(data: pixels as CFData))
        let image = try XCTUnwrap(CGImage(width: side, height: side, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: side / 8, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "com.compuserve.gif" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth as String] as? Int, side)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight as String] as? Int, side)
        XCTAssertLessThan(data.length, 100000)
        XCTAssertNil(ImageDecodeEngine.decode(data as Data, options: ImageDecodeOptions(maxPixelSize: 64)))
    }

    func testUnclassifiedImageIOThumbnailReservesFullCanvas() {
        XCTAssertEqual(ImageDecodeWorkingSet.imageIOBytes(width: 10000, height: 10000, maximum: 64, thumbnail: true, bitsPerComponent: 8), 800000000)
        for type in ["com.compuserve.gif", "public.png", "public.tiff", "com.microsoft.bmp", "public.avif", "unknown"] {
            for depth in [8, 16, 32] {
                XCTAssertFalse(ImageDecodeWorkingSet.supportsImageIOSubsampling(type: type))
                XCTAssertEqual(ImageDecodeWorkingSet.imageIOBytes(width: 10000, height: 10000, maximum: 64, thumbnail: true, bitsPerComponent: depth, type: type), ImageDecodeWorkingSet.rasterBytes(width: 10000, height: 10000, webP: false, bitsPerComponent: depth), type)
            }
        }
    }

    func testOrdinaryFullCanvasFormatsStillProduceThumbnails() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 128, height: 96, bitsPerComponent: 8, bytesPerRow: 0, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo))
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 128, height: 96))
        let image = try XCTUnwrap(context.makeImage())
        for (type, frames) in [("com.compuserve.gif", 1), ("public.png", 1), ("public.png", 2), ("public.tiff", 1), ("com.microsoft.bmp", 1)] {
            let data = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type as CFString, frames, nil))
            for _ in 0 ..< frames {
                CGImageDestinationAddImage(destination, image, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.1]] as CFDictionary)
            }
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            let output = try XCTUnwrap(ImageDecodeEngine.decode(data as Data, options: ImageDecodeOptions(maxPixelSize: 64)))
            let result = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
            XCTAssertEqual(result.image?.width, 64)
            XCTAssertEqual(result.image?.height, 48)
            XCTAssertEqual(result.frameCount, frames)
        }
    }

    func testTinyJPEGThumbnailReservesTheSubsampledDecoderCanvas() throws {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(try jpeg() as CFData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceSubsampleFactor: 8, kCGImageSourceShouldCache: false] as CFDictionary))
        XCTAssertEqual(decoded.width, width / 8)
        XCTAssertEqual(decoded.height, height / 8)
        let decodedBytes = ImageDecodeWorkingSet.rasterBytes(width: decoded.width, height: decoded.height, webP: false)
        XCTAssertGreaterThanOrEqual(ImageDecodeWorkingSet.imageIOBytes(width: width, height: height, maximum: 64, thumbnail: true, bitsPerComponent: 8, type: "public.jpeg"), decodedBytes)
    }

    func testJPEGAndHEIFFactorOneThumbnailsReserveFullDecoderCanvas() {
        for type in ["public.jpeg", "public.heic", "public.heif"] {
            for depth in [8, 10, 16] {
                XCTAssertEqual(ImageDecodeWorkingSet.imageIOBytes(width: width, height: height, maximum: 4096, thumbnail: true, bitsPerComponent: depth, type: type), ImageDecodeWorkingSet.rasterBytes(width: width, height: height, webP: false, bitsPerComponent: depth))
            }
        }
    }

    func testJPEGPreviewKeepsRequestedSizeWhenFullCanvasFitsAndDoesNotDownsampleForContention() throws {
        let data = try jpeg(width: 6144, height: 4608)
        var pressure: ImageDecodeWorkingSet? = ImageDecodeWorkingSet()
        try pressure?.reserve(200 * 1024 * 1024)
        let busy = ImageDecodeEngine.decode(data, options: ImageDecodeOptions(maxPixelSize: 4096))
        XCTAssertEqual(busy?.2["status"] as? String, "busy")
        pressure = nil
        let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: ImageDecodeOptions(maxPixelSize: 4096)))
        let image = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2)?.image)
        XCTAssertEqual(image.width, 4096)
        XCTAssertEqual(image.height, 3072)
    }

    func testHighResolutionEightAndTenBitJPEGDecodePreviewAndTinyThumbnailWithinBudget() throws {
        for depth in [8, 10] {
            try autoreleasepool {
                let data = depth == 8 ? try jpeg() : tenBitLosslessJPEG()
                let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
                let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
                XCTAssertEqual(properties[kCGImagePropertyDepth as String] as? Int, depth)
                XCTAssertEqual(properties[kCGImagePropertyPixelWidth as String] as? Int, width)
                XCTAssertEqual(properties[kCGImagePropertyPixelHeight as String] as? Int, height)
                for maximum in [4096, 64] {
                    try autoreleasepool {
                        let admittedMaximum = maximum == 4096 ? 4032 : maximum
                        let rasterBytes = ImageDecodeWorkingSet.imageIOBytes(width: width, height: height, maximum: admittedMaximum, thumbnail: true, bitsPerComponent: depth, type: "public.jpeg")
                        let reservation = data.count * 9 + 65536 + rasterBytes + admittedMaximum * admittedMaximum * 8
                        XCTAssertLessThan(reservation, ImageDecodeWorkingSet.maximumBytes)
                        let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: ImageDecodeOptions(maxPixelSize: maximum)))
                        XCTAssertNil(output.2["status"])
                        let result = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
                        let image = try XCTUnwrap(result.image)
                        XCTAssertEqual(result.originalSize, CGSize(width: width, height: height))
                        XCTAssertEqual(image.width, admittedMaximum)
                        XCTAssertEqual(image.height, admittedMaximum * 3 / 4)
                        XCTAssertNotNil(image.dataProvider?.data)
                    }
                }
            }
        }
    }

    func testThumbnailAdmissionUsesBoundedRasterAndFullImageAdmissionKeepsCanvasCost() {
        for type in ["public.jpeg", "public.heic", "public.heif"] {
            XCTAssertTrue(ImageDecodeWorkingSet.supportsImageIOSubsampling(type: type))
            XCTAssertEqual(ImageDecodeWorkingSet.imageIOBytes(width: width, height: height, maximum: 64, thumbnail: true, bitsPerComponent: 8, type: type), (width / 8) * (height / 8) * 8)
        }
        for depth in [8, 10, 16, 32] {
            let full = ImageDecodeWorkingSet.rasterBytes(width: width, height: height, webP: false, bitsPerComponent: depth)
            XCTAssertEqual(ImageDecodeWorkingSet.imageIOBytes(width: width, height: height, maximum: 64, thumbnail: false, bitsPerComponent: depth, type: "public.jpeg"), full)
            XCTAssertEqual(ImageDecodeWorkingSet.imageIOBytes(width: width, height: height, maximum: width, thumbnail: true, bitsPerComponent: depth, type: "public.jpeg"), full)
            XCTAssertEqual(ImageDecodeWorkingSet.imageIOBytes(width: width, height: height, maximum: 64, thumbnail: true, bitsPerComponent: depth, type: "public.jpeg"), ImageDecodeWorkingSet.rasterBytes(width: width / 8, height: height / 8, webP: false, bitsPerComponent: depth))
            XCTAssertEqual(ImageDecodeWorkingSet.imageIOBytes(width: height, height: width, maximum: 64, thumbnail: true, bitsPerComponent: depth, type: "public.jpeg"), ImageDecodeWorkingSet.rasterBytes(width: height / 8, height: width / 8, webP: false, bitsPerComponent: depth))
        }
        XCTAssertEqual(ImageDecodeWorkingSet.subsampleFactor(width: width, height: height, maximum: 4096), 1)
        XCTAssertEqual(ImageDecodeWorkingSet.subsampleFactor(width: width, height: height, maximum: 4032), 2)
        XCTAssertEqual(ImageDecodeWorkingSet.subsampleFactor(width: width, height: height, maximum: 2016), 4)
        XCTAssertEqual(ImageDecodeWorkingSet.subsampleFactor(width: width, height: height, maximum: 64), 8)
    }
}

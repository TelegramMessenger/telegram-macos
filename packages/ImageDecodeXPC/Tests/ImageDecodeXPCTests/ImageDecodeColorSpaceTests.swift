import XCTest
import CoreGraphics
import ImageIO
import IOSurface
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

final class ImageDecodeColorSpaceTests: XCTestCase {
    private var listener: NSXPCListener!
    private var service: ImageDecodeService!
    private var client: ImageDecodeClient!

    override func setUp() {
        service = ImageDecodeService()
        service.requiresSandbox = false
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        client = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
    }

    override func tearDown() {
        client = nil
        service.invalidateAll()
        listener.invalidate()
        listener = nil
        service = nil
    }

    private func options(_ name: CFString) throws -> ImageDecodeOptions {
        var options = ImageDecodeOptions(maxPixelSize: 65)
        options.displayColorSpace = try XCTUnwrap(ImageDecodeColorSpace(try XCTUnwrap(CGColorSpace(name: name))))
        return options
    }

    private func fixture(_ name: CFString = CGColorSpace.displayP3, depth: Int = 8) throws -> Data {
        let space = try XCTUnwrap(CGColorSpace(name: name))
        let context = try XCTUnwrap(CGContext(data: nil, width: 65, height: 37, bitsPerComponent: depth, bytesPerRow: 0, space: space, bitmapInfo: depth == 8 ? ImageDecodeLimits.bitmapInfo : CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
        context.setBlendMode(.copy)
        context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [0.9, 0.25, 0.1, 0.5])))
        context.fill(CGRect(x: 0, y: 0, width: 65, height: 37))
        context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [0, 1, 0, 1])))
        context.fill(CGRect(x: 32, y: 0, width: 33, height: 37))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func reference(_ data: Data, options: ImageDecodeOptions) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary))
        let thumbnail = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: options.maxPixelSize,
            kCGImageSourceShouldCache: false
        ] as CFDictionary))
        let named = options.preserveSourceColorSpace ? ImageDecodeNamedColorSpace.preserving(thumbnail.colorSpace) : nil
        let space = try named?.colorSpace ?? XCTUnwrap(options.displayColorSpace).colorSpace
        let context = try XCTUnwrap(CGContext(data: nil, width: thumbnail.width, height: thumbnail.height, bitsPerComponent: named?.bitsPerComponent ?? 8, bytesPerRow: ImageDecodeLimits.bytesPerRow(width: thumbnail.width, bytesPerPixel: named?.bytesPerPixel ?? 4), space: space, bitmapInfo: named?.bitmapInfo ?? ImageDecodeLimits.bitmapInfo))
        context.interpolationQuality = .high
        context.draw(thumbnail, in: CGRect(x: 0, y: 0, width: thumbnail.width, height: thumbnail.height))
        return try XCTUnwrap(context.makeImage())
    }

    private func remote(_ data: Data, options: ImageDecodeOptions) throws -> CGImage {
        let completed = expectation(description: "display pixels decoded")
        var image: CGImage?
        client.decode(data, options: options) {
            image = $0?.image
            completed.fulfill()
        }
        wait(for: [completed], timeout: 10)
        return try XCTUnwrap(image)
    }

    private func pixelRows(_ image: CGImage) throws -> Data {
        let pixels = try XCTUnwrap(image.dataProvider?.data as Data?)
        var result = Data()
        for row in 0 ..< image.height {
            result.append(pixels.subdata(in: row * image.bytesPerRow ..< row * image.bytesPerRow + image.width * (image.bitsPerPixel / 8)))
        }
        return result
    }

    func testSourceBitDepthIsOptInAndKeepsWideGamutAndCacheSeparation() throws {
        for name in [CGColorSpace.displayP3, CGColorSpace.adobeRGB1998, CGColorSpace.itur_2020] {
            let data = try fixture(name)
            var options = ImageDecodeOptions(maxPixelSize: 65)
            options.preserveSourceColorSpace = true
            let ordinary = try remote(data, options: options)
            XCTAssertEqual(ordinary.bitsPerComponent, 16)
            options.preserveSourceBitDepth = true
            let image = try remote(data, options: options)
            if ordinary.colorSpace?.name == CGColorSpace.extendedLinearSRGB {
                XCTAssertEqual(image.bitsPerComponent, 16)
                XCTAssertEqual(try pixelRows(image), try pixelRows(ordinary))
                continue
            }
            XCTAssertEqual(image.bitsPerComponent, 8)
            XCTAssertEqual(image.colorSpace?.name, name)
            var referenceOptions = ImageDecodeOptions(maxPixelSize: 65)
            referenceOptions.displayColorSpace = try XCTUnwrap(ImageDecodeColorSpace(try XCTUnwrap(CGColorSpace(name: name))))
            XCTAssertEqual(try pixelRows(image), try pixelRows(reference(data, options: referenceOptions)))
            options.preserveSourceBitDepth = false
            XCTAssertEqual(try remote(data, options: options).bitsPerComponent, 16)
        }
    }

    private func isolated(_ data: Data, preservingSourceColorSpace: Bool = false, preservingSourceBitDepth: Bool = false) throws -> CGImage {
        let completed = expectation(description: "isolated image decoded")
        let client = self.client!
        var image: CGImage?
        DispatchQueue.global().async {
            image = isolatedCGImage(data: data, maxPixelSize: 65, client: client, preservingSourceColorSpace: preservingSourceColorSpace, preservingSourceBitDepth: preservingSourceBitDepth)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 10)
        return try XCTUnwrap(image)
    }

    func testWallpaperDecodesKeepEightBitWideGamutSourcesAtHalfTheBytes() throws {
        let eightBit = try fixture(CGColorSpace.displayP3)
        let wide = try isolated(eightBit, preservingSourceColorSpace: true)
        let kept = try isolated(eightBit, preservingSourceColorSpace: true, preservingSourceBitDepth: true)
        XCTAssertEqual(wide.bitsPerComponent, 16)
        XCTAssertEqual(kept.bitsPerComponent, 8)
        XCTAssertEqual(kept.colorSpace?.name, CGColorSpace.displayP3)
        XCTAssertEqual(kept.width, wide.width)
        XCTAssertEqual(kept.height, wide.height)
        XCTAssertEqual(kept.bitsPerPixel * 2, wide.bitsPerPixel)
        let sixteenBit = try fixture(CGColorSpace.displayP3, depth: 16)
        XCTAssertEqual(try isolated(sixteenBit, preservingSourceColorSpace: true, preservingSourceBitDepth: true).bitsPerComponent, 16)
        let display = try isolated(eightBit, preservingSourceBitDepth: true)
        XCTAssertEqual(display.bitsPerComponent, 8)
        XCTAssertEqual(display.colorSpace?.name, ImageDecodeLimits.colorSpace.name)
    }

    func testSourceBitDepthKeepsHighPrecisionAndExtendedRange() throws {
        for name in [CGColorSpace.displayP3, CGColorSpace.adobeRGB1998, CGColorSpace.itur_2020, CGColorSpace.rommrgb] {
            let data = try fixture(name, depth: 16)
            var options = ImageDecodeOptions(maxPixelSize: 65)
            options.preserveSourceColorSpace = true
            let ordinary = try remote(data, options: options)
            options.preserveSourceBitDepth = true
            let image = try remote(data, options: options)
            XCTAssertEqual(image.bitsPerComponent, 16)
            XCTAssertEqual(image.colorSpace?.name, ordinary.colorSpace?.name)
            XCTAssertEqual(try pixelRows(image), try pixelRows(ordinary))
        }
    }

    func testSourceBitDepthReplyRequiresOptInAndValidLayout() throws {
        var options = ImageDecodeOptions(maxPixelSize: 65)
        options.preserveSourceColorSpace = true
        options.preserveSourceBitDepth = true
        let output = try XCTUnwrap(ImageDecodeEngine.decode(try fixture(), options: options))
        XCTAssertNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2, preserveSourceColorSpace: true))
        let metadata = output.2.mutableCopy() as! NSMutableDictionary
        for opaque in [false, true] {
            metadata["opaque"] = opaque
            let result = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: metadata, preserveSourceColorSpace: true, preserveSourceBitDepth: true))
            XCTAssertEqual(result.image?.alphaInfo, opaque ? .noneSkipFirst : .premultipliedFirst)
            XCTAssertEqual(result.image?.bitsPerComponent, 8)
            XCTAssertEqual(result.image?.colorSpace?.name, CGColorSpace.displayP3)
        }
        for invalid: Any in [-1, 0, 16, 32, 8.5, true, "8"] {
            metadata["sourceBitsPerComponent"] = invalid
            XCTAssertNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: metadata, preserveSourceColorSpace: true, preserveSourceBitDepth: true))
        }
        metadata["sourceBitsPerComponent"] = 8
        metadata["namedColorSpace"] = ImageDecodeNamedColorSpace.extendedLinearSRGB.rawValue
        XCTAssertNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: metadata, preserveSourceColorSpace: true, preserveSourceBitDepth: true))
    }

    func testDisplayColorSpacesRoundTripWithoutChangingTheirProfiles() throws {
        for name in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
            let original = try XCTUnwrap(ImageDecodeColorSpace(try XCTUnwrap(CGColorSpace(name: name))))
            let decoded = try XCTUnwrap(ImageDecodeColorSpace(iccData: original.profile))
            XCTAssertEqual(decoded.profile, original.profile)
            XCTAssertEqual(decoded.colorSpace.model, .rgb)
            XCTAssertTrue(CFEqual(decoded.colorSpace, original.colorSpace))
            var options = ImageDecodeOptions()
            options.displayColorSpace = original
            XCTAssertEqual(options.dictionary["colorSpace"] as? Data, original.profile)
        }
    }

    func testDisplayPixelsMatchLocalRenderingWithAlignedPremultipliedBGRA() throws {
        let data = try fixture()
        for name in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
            let options = try options(name)
            let actual = try remote(data, options: options)
            let expected = try reference(data, options: options)
            XCTAssertEqual(actual.width, 65)
            XCTAssertEqual(actual.height, 37)
            XCTAssertEqual(actual.bitsPerComponent, 8)
            XCTAssertEqual(actual.bitsPerPixel, 32)
            XCTAssertEqual(actual.alphaInfo, .premultipliedFirst)
            XCTAssertEqual(actual.bitmapInfo, CGBitmapInfo(rawValue: ImageDecodeLimits.bitmapInfo))
            XCTAssertEqual(actual.bytesPerRow, ImageDecodeLimits.bytesPerRow(width: actual.width))
            XCTAssertEqual(actual.bytesPerRow % 64, 0)
            XCTAssertTrue(CFEqual(try XCTUnwrap(actual.colorSpace), try XCTUnwrap(options.displayColorSpace).colorSpace))
            XCTAssertEqual(try pixelRows(actual), try pixelRows(expected))
            let pixels = try pixelRows(actual)
            XCTAssertTrue(stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] > 0 && pixels[$0] < 255 })
        }
    }

    func testDisplayThumbnailOptionsDecodeOpaquePhotosStraightIntoTheViewerSpace() throws {
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        XCTAssertNil(ImageDecodeOptions(displayThumbnail: 0, colorSpace: p3))
        XCTAssertNil(ImageDecodeOptions(displayThumbnail: .nan, colorSpace: p3))
        XCTAssertNil(ImageDecodeOptions(displayThumbnail: .infinity, colorSpace: p3))
        XCTAssertNil(ImageDecodeOptions(displayThumbnail: CGFloat(ImageDecodeLimits.maximumSide + 1), colorSpace: p3))
        XCTAssertNil(ImageDecodeOptions(displayThumbnail: 64, colorSpace: CGColorSpaceCreateDeviceGray()))
        let srgbOptions = try XCTUnwrap(ImageDecodeOptions(displayThumbnail: 64.7, colorSpace: ImageDecodeLimits.colorSpace))
        XCTAssertNil(srgbOptions.displayColorSpace)
        XCTAssertEqual(srgbOptions.maxPixelSize, 64)
        XCTAssertTrue(srgbOptions.thumbnail)
        XCTAssertTrue(srgbOptions.transform)
        let p3Options = try XCTUnwrap(ImageDecodeOptions(displayThumbnail: 65, colorSpace: p3))
        XCTAssertTrue(CFEqual(try XCTUnwrap(p3Options.displayColorSpace).colorSpace, p3))

        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 65, height: 37, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.9, green: 0.25, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 65, height: 37))
        context.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        context.fill(CGRect(x: 32, y: 0, width: 33, height: 37))
        let encoded = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(encoded, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let jpeg = encoded as Data

        let viewer = try remote(jpeg, options: p3Options)
        XCTAssertEqual(viewer.alphaInfo, .noneSkipFirst)
        XCTAssertTrue(CFEqual(try XCTUnwrap(viewer.colorSpace), p3))
        XCTAssertEqual(try pixelRows(viewer), try pixelRows(try reference(jpeg, options: p3Options)))
        let window = try remote(jpeg, options: srgbOptions)
        XCTAssertEqual(window.alphaInfo, .noneSkipFirst)
        XCTAssertTrue(CFEqual(try XCTUnwrap(window.colorSpace), ImageDecodeLimits.colorSpace))
        XCTAssertNotEqual(try pixelRows(viewer), try pixelRows(window))
    }

    func testOpaqueTaggedSourcesConvertLikeADirectDrawIntoEveryOutputSpace() throws {
        for sourceName in [CGColorSpace.displayP3, CGColorSpace.adobeRGB1998, CGColorSpace.sRGB] {
            let space = try XCTUnwrap(CGColorSpace(name: sourceName))
            let context = try XCTUnwrap(CGContext(data: nil, width: 96, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            for index in 0 ..< 6 {
                let components: [CGFloat] = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [0.95, 0.85, 0.1], [0.1, 0.12, 0.15], [0.5, 0.5, 0.5]][index] + [1]
                context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: components)))
                context.fill(CGRect(x: index * 16, y: 0, width: 16, height: 64))
            }
            let encoded = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(encoded, "public.jpeg" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            let jpeg = encoded as Data
            for outputName in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
                let options = try options(outputName)
                let actual = try pixelRows(try remote(jpeg, options: options))
                let expected = try pixelRows(try reference(jpeg, options: options))
                XCTAssertEqual(actual.count, expected.count)
                var largest = 0
                for index in actual.indices {
                    largest = max(largest, abs(Int(actual[index]) - Int(expected[index])))
                }
                XCTAssertLessThanOrEqual(largest, 2, "\(sourceName) into \(outputName)")
                XCTAssertTrue(stride(from: 3, to: actual.count, by: 4).allSatisfy { actual[$0] == 255 })
            }
        }
    }

    func testOnlyEightBitStandardRangeSourcesTakeTheVImagePath() throws {
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let srgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        func opaque(bits: Int, space: CGColorSpace) throws -> CGImage {
            let info = bits == 8 ? CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
            let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: bits, bytesPerRow: 0, space: space, bitmapInfo: info))
            context.setFillColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            return try XCTUnwrap(context.makeImage())
        }
        XCTAssertNotNil(ImageDecodeDisplayConversion.converter(source: try opaque(bits: 8, space: p3), destination: srgb))
        XCTAssertNil(ImageDecodeDisplayConversion.converter(source: try opaque(bits: 16, space: p3), destination: srgb), "16-bit sources keep the direct draw")
        if #available(macOS 11.0, *), let pq = CGColorSpace(name: CGColorSpace.displayP3_PQ) {
            XCTAssertNil(ImageDecodeDisplayConversion.converter(source: try opaque(bits: 8, space: pq), destination: srgb), "HDR sources keep the tone-mapping draw")
        }
    }

    func testClientCacheSeparatesDisplaysForIdenticalEncodedBytes() throws {
        let data = try fixture()
        let srgbOptions = try options(CGColorSpace.sRGB)
        let p3Options = try options(CGColorSpace.displayP3)
        let srgb = try remote(data, options: srgbOptions)
        XCTAssertNil(client.decodeSynchronously(data, options: p3Options))
        let p3 = try remote(data, options: p3Options)
        let cachedSRGB = try XCTUnwrap(client.decodeSynchronously(data, options: srgbOptions)?.image)
        let cachedP3 = try XCTUnwrap(client.decodeSynchronously(data, options: p3Options)?.image)
        XCTAssertTrue(CFEqual(try XCTUnwrap(cachedSRGB.colorSpace), try XCTUnwrap(srgbOptions.displayColorSpace).colorSpace))
        XCTAssertTrue(CFEqual(try XCTUnwrap(cachedP3.colorSpace), try XCTUnwrap(p3Options.displayColorSpace).colorSpace))
        XCTAssertEqual(try pixelRows(cachedSRGB), try pixelRows(srgb))
        XCTAssertEqual(try pixelRows(cachedP3), try pixelRows(p3))
        XCTAssertNotEqual(try pixelRows(srgb), try pixelRows(p3))
    }

    func testProfilePreservingAdapterUsesDisplayP3WithoutChangingDefaultThumbnailOutput() throws {
        let data = try fixture()
        var p3Options = ImageDecodeOptions(maxPixelSize: 65)
        p3Options.displayColorSpace = .displayP3
        let p3 = try remote(data, options: p3Options)
        let srgb = try remote(data, options: ImageDecodeOptions(maxPixelSize: 65))
        let preserved = try XCTUnwrap(isolatedCGImage(data: data, maxPixelSize: 65, client: client, displayColorSpace: .displayP3))
        let thumbnail = try XCTUnwrap(isolatedCGImage(data: data, maxPixelSize: 65, client: client))
        XCTAssertTrue(CFEqual(try XCTUnwrap(preserved.colorSpace), ImageDecodeColorSpace.displayP3.colorSpace))
        XCTAssertTrue(CFEqual(try XCTUnwrap(thumbnail.colorSpace), ImageDecodeLimits.colorSpace))
        XCTAssertEqual(try pixelRows(preserved), try pixelRows(p3))
        XCTAssertEqual(try pixelRows(preserved), try pixelRows(reference(data, options: p3Options)))
        XCTAssertEqual(try pixelRows(thumbnail), try pixelRows(srgb))
        XCTAssertNotEqual(try pixelRows(preserved), try pixelRows(thumbnail))
        XCTAssertEqual(thumbnail.bitsPerComponent, 8)
        XCTAssertEqual(thumbnail.bitmapInfo.rawValue, ImageDecodeLimits.bitmapInfo)
    }

    func testLargeDisplayProfileSkipsMainThreadIdentityLookupButRemainsCachedOnWorkers() throws {
        var profile = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)?.copyICCData()) as Data
        profile.count = ImageDecodeLimits.maximumMainThreadLookupBytes + 4
        let length = UInt32(profile.count)
        profile.replaceSubrange(0 ..< 4, with: [UInt8(length >> 24), UInt8((length >> 16) & 255), UInt8((length >> 8) & 255), UInt8(length & 255)])
        profile.replaceSubrange(84 ..< 100, with: Data(count: 16))
        var options = ImageDecodeOptions(maxPixelSize: 65)
        options.displayColorSpace = try XCTUnwrap(ImageDecodeColorSpace(iccData: profile))
        var padded = try fixture()
        padded.append(Data(count: ImageDecodeLimits.maximumMainThreadLookupBytes))
        let data = padded
        let image = try remote(data, options: options)
        XCTAssertTrue(Thread.isMainThread)
        XCTAssertNil(client.decodeSynchronously(data, options: options))
        let completed = expectation(description: "worker retrieves cached pixels without a decode")
        let client = try XCTUnwrap(self.client)
        DispatchQueue.global(qos: .userInitiated).async {
            let lookup = ImageDecodeCacheLookup.perform { client.decodeSynchronously(data, options: options) }
            XCTAssertFalse(lookup.missed)
            XCTAssertTrue(lookup.value?.image === image)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 5)
    }

    func testSourceRGBProfilesAndOutOfP3GreensSurviveAnonymousTransport() throws {
        for name in [CGColorSpace.adobeRGB1998, CGColorSpace.itur_2020, CGColorSpace.displayP3] {
            let data = try fixture(name)
            var options = ImageDecodeOptions(maxPixelSize: 65)
            options.preserveSourceColorSpace = true
            let actual = try remote(data, options: options)
            let expected = try reference(data, options: options)
            XCTAssertTrue(CFEqual(try XCTUnwrap(actual.colorSpace), try XCTUnwrap(expected.colorSpace)))
            XCTAssertEqual(try pixelRows(actual), try pixelRows(expected))
            let cached = try XCTUnwrap(isolatedCGImage(data: data, maxPixelSize: 65, client: client, preservingSourceColorSpace: true))
            XCTAssertTrue(CFEqual(try XCTUnwrap(cached.colorSpace), try XCTUnwrap(expected.colorSpace)))
            XCTAssertEqual(try pixelRows(cached), try pixelRows(expected))
            let srgb = try remote(data, options: ImageDecodeOptions(maxPixelSize: 65))
            XCTAssertTrue(CFEqual(try XCTUnwrap(srgb.colorSpace), ImageDecodeLimits.colorSpace))
            XCTAssertNotEqual(try pixelRows(actual), try pixelRows(srgb))
            if name != CGColorSpace.displayP3 {
                let p3 = try remote(data, options: try self.options(CGColorSpace.displayP3))
                XCTAssertNotEqual(try pixelRows(actual), try pixelRows(p3))
                XCTAssertFalse(CFEqual(try XCTUnwrap(actual.colorSpace), ImageDecodeColorSpace.displayP3.colorSpace))
            }
        }
    }

    func testSourceSpaceReplyRejectsMissingUnknownAndICCValues() throws {
        var options = ImageDecodeOptions(maxPixelSize: 65)
        options.preserveSourceColorSpace = true
        let output = try XCTUnwrap(ImageDecodeEngine.decode(try fixture(CGColorSpace.adobeRGB1998), options: options))
        let result = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2, preserveSourceColorSpace: true))
        XCTAssertNotNil(result.sourceColorSpace)
        XCTAssertNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
        let metadata = output.2.mutableCopy() as! NSMutableDictionary
        metadata.removeObject(forKey: "namedColorSpace")
        XCTAssertNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: metadata, preserveSourceColorSpace: true))
        for invalid: Any in [0, -1, 6, 1.5, Data([1, 2, 3]), "invalid"] {
            metadata["namedColorSpace"] = invalid
            XCTAssertNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: metadata, preserveSourceColorSpace: true))
        }
        options.displayColorSpace = .displayP3
        XCTAssertNil(DecodeOptions(options.dictionary))
        XCTAssertNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2, displayColorSpace: .displayP3, preserveSourceColorSpace: true))
    }

    func testSourcePreservationReturnsANamedSpaceAndNeverAcceptsServiceICC() throws {
        var options = ImageDecodeOptions(maxPixelSize: 65)
        options.preserveSourceColorSpace = true
        let output = try XCTUnwrap(ImageDecodeEngine.decode(try fixture(CGColorSpace.itur_2020), options: options))
        XCTAssertNil(output.2["colorSpace"])
        XCTAssertNotNil(output.2["namedColorSpace"] as? Int)
        let image = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2, preserveSourceColorSpace: true)?.image)
        XCTAssertEqual(image.bitsPerComponent, 16)
        let metadata = output.2.mutableCopy() as! NSMutableDictionary
        metadata.removeObject(forKey: "namedColorSpace")
        metadata["colorSpace"] = try XCTUnwrap(CGColorSpace(name: CGColorSpace.itur_2020)?.copyICCData()) as Data
        XCTAssertNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: metadata, preserveSourceColorSpace: true))
    }

    func testWidePixelsHaveBoundedAlignedStorageAndRejectMalformedRows() throws {
        for depth in [8, 16] {
            var options = ImageDecodeOptions(maxPixelSize: 65)
            options.preserveSourceColorSpace = true
            let output = try XCTUnwrap(ImageDecodeEngine.decode(try fixture(CGColorSpace.itur_2020, depth: depth), options: options))
            XCTAssertNil(output.0)
            let result = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2, preserveSourceColorSpace: true))
            let image = try XCTUnwrap(result.image)
            XCTAssertEqual(image.bitsPerComponent, 16)
            XCTAssertEqual(image.bitsPerPixel, 64)
            XCTAssertEqual(image.bytesPerRow % 64, 0)
            XCTAssertEqual(image.alphaInfo, .premultipliedLast)
            XCTAssertEqual(try pixelRows(image), try pixelRows(reference(try fixture(CGColorSpace.itur_2020, depth: depth), options: options)))
            let metadata = output.2.mutableCopy() as! NSMutableDictionary
            metadata["rowBytes"] = image.width * 4
            XCTAssertNil(ImageDecodeResult(surface: nil, pixels: output.1, metadata: metadata, preserveSourceColorSpace: true))
            metadata["rowBytes"] = image.bytesPerRow + 4
            XCTAssertNil(ImageDecodeResult(surface: nil, pixels: output.1, metadata: metadata, preserveSourceColorSpace: true))
        }
        for (width, height) in [(8192, 8192), (6001, 2795), (2795, 6001)] {
            let maximum = try XCTUnwrap(ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: 8192, bytesPerPixel: 8))
            let smaller = max(1, (min(width, height) * maximum + max(width, height) - 1) / max(width, height))
            XCTAssertLessThanOrEqual(ImageDecodeLimits.bytesPerRow(width: maximum, bytesPerPixel: 8) * smaller, ImageDecodeLimits.maximumOutputBytes)
            XCTAssertLessThanOrEqual(ImageDecodeLimits.bytesPerRow(width: smaller, bytesPerPixel: 8) * maximum, ImageDecodeLimits.maximumOutputBytes)
        }
    }

    func testUnlistedRGBSourceUsesExtendedLinearHalfFloatWithoutClipping() throws {
        let data = try fixture(CGColorSpace.rommrgb, depth: 16)
        var options = ImageDecodeOptions(maxPixelSize: 65)
        options.preserveSourceColorSpace = true
        let image = try remote(data, options: options)
        XCTAssertTrue(CFEqual(try XCTUnwrap(image.colorSpace), try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))))
        XCTAssertTrue(image.bitmapInfo.contains(.floatComponents))
        XCTAssertEqual(image.bitsPerComponent, 16)
        XCTAssertEqual(try pixelRows(image), try pixelRows(reference(data, options: options)))
        var components = [Float](repeating: 0, count: 4)
        try components.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 32, bytesPerRow: 16, space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
            let green = try XCTUnwrap(image.cropping(to: CGRect(x: 32, y: 0, width: 32, height: 37)))
            context.draw(green, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        XCTAssertLessThan(components[0], 0)
        XCTAssertGreaterThan(components[1], 1)
    }

    func testPreservedSVGReservesWidePixelStorageBeforeRendering() throws {
        let data = Data("<svg width=\"64\" height=\"64\"><path fill=\"#00ff00\" d=\"M0 0h64v64H0z\"/></svg>".utf8)
        var options = ImageDecodeOptions(maxPixelSize: 64, format: .svg)
        options.size = CGSize(width: 64, height: 64)
        options.preserveSourceColorSpace = true
        let required = data.count + ImageDecodeWorkingSet.svgParserBytes(inputBytes: data.count) * 2 + 64 * 64 * 24
        let competing = ImageDecodeWorkingSet()
        try competing.reserve(ImageDecodeWorkingSet.maximumBytes - required + 1)
        let busy = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options))
        XCTAssertEqual(busy.2["status"] as? String, "busy")
        options.preserveSourceColorSpace = false
        let ordinary = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options))
        XCTAssertNotNil(ImageDecodeResult(surface: ordinary.0, pixels: ordinary.1, metadata: ordinary.2)?.image)
        withExtendedLifetime(competing) {}
    }

    func testInvalidAndNonRGBRequestProfilesAreRejected() throws {
        let gray = try XCTUnwrap(CGColorSpace(name: CGColorSpace.genericGrayGamma2_2))
        XCTAssertNil(ImageDecodeColorSpace(gray))
        let grayProfile = try XCTUnwrap(gray.copyICCData()) as Data
        let invalid: [Any] = [Data(), Data([1, 2, 3]), grayProfile, Data(count: ImageDecodeLimits.maximumColorSpaceBytes + 1), "sRGB"]
        for profile in invalid {
            let dictionary = ImageDecodeOptions().dictionary.mutableCopy() as! NSMutableDictionary
            dictionary["colorSpace"] = profile
            XCTAssertNil(DecodeOptions(dictionary))
            if let profile = profile as? Data { XCTAssertNil(ImageDecodeColorSpace(iccData: profile)) }
        }
    }

    func testReplyProfileMustMatchTheRequestedDisplay() throws {
        let options = try options(CGColorSpace.displayP3)
        let profile = try XCTUnwrap(options.displayColorSpace)
        let output = try XCTUnwrap(ImageDecodeEngine.decode(try fixture(), options: options))
        XCTAssertNotNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2, displayColorSpace: profile))
        XCTAssertNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
        let metadata = output.2.mutableCopy() as! NSMutableDictionary
        metadata.removeObject(forKey: "colorSpace")
        XCTAssertNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: metadata, displayColorSpace: profile))
        metadata["colorSpace"] = try XCTUnwrap(try self.options(CGColorSpace.sRGB).displayColorSpace).profile
        XCTAssertNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: metadata, displayColorSpace: profile))
        metadata["colorSpace"] = "invalid"
        XCTAssertNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: metadata, displayColorSpace: profile))
    }

    func testSurfaceWrappingUsesTheRequestedDisplayAndIdenticalPixels() throws {
        let options = try options(CGColorSpace.displayP3)
        let data = try fixture()
        let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options))
        guard let surface = output.0 else { throw XCTSkip("IOSurface allocation is unavailable in this execution sandbox") }
        XCTAssertNil(output.1)
        let image = try XCTUnwrap(ImageDecodeResult(surface: surface, metadata: output.2, displayColorSpace: options.displayColorSpace)?.image)
        XCTAssertEqual(image.bytesPerRow, surface.bytesPerRow)
        XCTAssertTrue(CFEqual(try XCTUnwrap(image.colorSpace), try XCTUnwrap(options.displayColorSpace).colorSpace))
        XCTAssertEqual(try pixelRows(image), try pixelRows(reference(data, options: options)))
    }

    func testThumbnailLimitIncludesAlignedStorageInBothOrientations() throws {
        for (width, height) in [(4097, 4095), (6001, 2795), (8192, 8192)] {
            let maximum = try XCTUnwrap(ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: 8192))
            XCTAssertGreaterThan(maximum, 0)
            XCTAssertLessThan(maximum, max(width, height))
            let smaller = max(1, (min(width, height) * maximum + max(width, height) - 1) / max(width, height))
            XCTAssertLessThanOrEqual(ImageDecodeLimits.bytesPerRow(width: maximum) * smaller, ImageDecodeLimits.maximumOutputBytes)
            XCTAssertLessThanOrEqual(ImageDecodeLimits.bytesPerRow(width: smaller) * maximum, ImageDecodeLimits.maximumOutputBytes)
            XCTAssertEqual(ImageDecodeLimits.thumbnailMaximum(width: height, height: width, requested: 8192), maximum)
        }
        XCTAssertEqual(ImageDecodeLimits.thumbnailMaximum(width: 65, height: 37, requested: 8192), 65)
        XCTAssertEqual(ImageDecodeLimits.thumbnailMaximum(width: 37, height: 65, requested: 8192), 65)
        XCTAssertEqual(ImageDecodeLimits.thumbnailMaximum(width: 65, height: 37, requested: 32), 32)
    }
}

import XCTest
import CoreGraphics
import ImageIO
import IOSurface
import BoundedMemory
import ImageDecodeCore
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

final class ImageDecodeColorSpaceTests: ImageDecodeLiveTestCase {
    private func displayOptions(_ name: CFString) throws -> ImageDecodeOptions {
        var options = ImageDecodeOptions(maxPixelSize: 65)
        options.displayColorSpace = try XCTUnwrap(ImageDecodeColorSpace(try XCTUnwrap(CGColorSpace(name: name))))
        return options
    }

    private func preserveOptions(bitDepth: Bool = false) -> ImageDecodeOptions {
        var options = ImageDecodeOptions(maxPixelSize: 65)
        options.preserveSourceColorSpace = true
        options.preserveSourceBitDepth = bitDepth
        return options
    }

    private func fixture(_ name: CFString = CGColorSpace.displayP3, depth: Int = 8) throws -> Data {
        let space = try XCTUnwrap(CGColorSpace(name: name))
        let info = depth == 8 ? ImageDecodeLimits.bitmapInfo : CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 65, height: 37, bitsPerComponent: depth, bytesPerRow: 0, space: space, bitmapInfo: info))
        ctx.setBlendMode(.copy)
        ctx.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [0.9, 0.25, 0.1, 0.5])))
        ctx.fill(CGRect(x: 0, y: 0, width: 65, height: 37))
        ctx.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [0, 1, 0, 1])))
        ctx.fill(CGRect(x: 32, y: 0, width: 33, height: 37))
        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return data as Data
    }

    private func reference(_ data: Data, options: ImageDecodeOptions) throws -> CGImage {
        let src = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary))
        let thumb = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: options.maxPixelSize, kCGImageSourceShouldCache: false] as CFDictionary))
        let named = options.preserveSourceColorSpace ? ImageDecodeNamedColorSpace.preserving(thumb.colorSpace) : nil
        let space = try named?.colorSpace ?? XCTUnwrap(options.displayColorSpace).colorSpace
        let ctx = try XCTUnwrap(CGContext(data: nil, width: thumb.width, height: thumb.height, bitsPerComponent: named?.bitsPerComponent ?? 8, bytesPerRow: ImageDecodeLimits.bytesPerRow(width: thumb.width, bytesPerPixel: named?.bytesPerPixel ?? 4), space: space, bitmapInfo: named?.bitmapInfo ?? ImageDecodeLimits.bitmapInfo))
        ctx.interpolationQuality = .high
        ctx.draw(thumb, in: CGRect(x: 0, y: 0, width: thumb.width, height: thumb.height))
        return try XCTUnwrap(ctx.makeImage())
    }

    private func remoteImage(_ data: Data, options: ImageDecodeOptions) throws -> CGImage {
        try XCTUnwrap(remote(data, options: options, timeout: 10)?.image)
    }

    private func isolated(_ data: Data, preservingSourceColorSpace: Bool = false, preservingSourceBitDepth: Bool = false) throws -> CGImage {
        let client = self.client!
        return try XCTUnwrap(onBackground(timeout: 10) {
            isolatedCGImage(data: data, maxPixelSize: 65, client: client, preservingSourceColorSpace: preservingSourceColorSpace, preservingSourceBitDepth: preservingSourceBitDepth)
        })
    }

    private var baseMetadata: [String: Any] {
        ["width": 16, "height": 16, "count": 1, "orientation": 1, "pixelWidth": 16, "pixelHeight": 16, "rowBytes": ImageDecodeLimits.bytesPerRow(width: 16), "properties": [:]]
    }

    func testSourceBitDepthWideGamutWallpaperAndHighPrecision() throws {
        for name in [CGColorSpace.displayP3, CGColorSpace.adobeRGB1998, CGColorSpace.itur_2020] {
            let data = try fixture(name)
            let ordinary = try remoteImage(data, options: preserveOptions())
            XCTAssertEqual(ordinary.bitsPerComponent, 16)
            let image = try remoteImage(data, options: preserveOptions(bitDepth: true))
            if ordinary.colorSpace?.name == CGColorSpace.extendedLinearSRGB {
                XCTAssertEqual(image.bitsPerComponent, 16); XCTAssertEqual(try pixelRows(image), try pixelRows(ordinary))
            } else {
                XCTAssertEqual(image.bitsPerComponent, 8); XCTAssertEqual(image.colorSpace?.name, name)
                XCTAssertEqual(try pixelRows(image), try pixelRows(reference(data, options: try displayOptions(name))))
                XCTAssertEqual(try remoteImage(data, options: preserveOptions()).bitsPerComponent, 16)
            }
        }
        for name in [CGColorSpace.displayP3, CGColorSpace.adobeRGB1998, CGColorSpace.itur_2020, CGColorSpace.rommrgb] {
            let data = try fixture(name, depth: 16)
            let ordinary = try remoteImage(data, options: preserveOptions())
            let image = try remoteImage(data, options: preserveOptions(bitDepth: true))
            XCTAssertEqual(image.bitsPerComponent, 16); XCTAssertEqual(image.colorSpace?.name, ordinary.colorSpace?.name)
            XCTAssertEqual(try pixelRows(image), try pixelRows(ordinary))
        }
        let eightBit = try fixture(CGColorSpace.displayP3)
        let wide = try isolated(eightBit, preservingSourceColorSpace: true)
        let kept = try isolated(eightBit, preservingSourceColorSpace: true, preservingSourceBitDepth: true)
        XCTAssertEqual(wide.bitsPerComponent, 16); XCTAssertEqual(kept.bitsPerComponent, 8); XCTAssertEqual(kept.colorSpace?.name, CGColorSpace.displayP3)
        XCTAssertEqual(kept.width, wide.width); XCTAssertEqual(kept.height, wide.height); XCTAssertEqual(kept.bitsPerPixel * 2, wide.bitsPerPixel)
        XCTAssertEqual(try isolated(try fixture(CGColorSpace.displayP3, depth: 16), preservingSourceColorSpace: true, preservingSourceBitDepth: true).bitsPerComponent, 16)
        let display = try isolated(eightBit, preservingSourceBitDepth: true)
        XCTAssertEqual(display.bitsPerComponent, 8); XCTAssertEqual(display.colorSpace?.name, ImageDecodeLimits.colorSpace.name)
    }

    func testDisplayColorSpacesRoundTripThumbnailsDirectDrawAndVImageGating() throws {
        let data = try fixture()
        for name in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
            let original = try XCTUnwrap(ImageDecodeColorSpace(try XCTUnwrap(CGColorSpace(name: name))))
            let decoded = try XCTUnwrap(ImageDecodeColorSpace(iccData: original.profile))
            XCTAssertEqual(decoded.profile, original.profile); XCTAssertEqual(decoded.colorSpace.model, .rgb); XCTAssertTrue(CFEqual(decoded.colorSpace, original.colorSpace))
            let options = try displayOptions(name)
            XCTAssertEqual(options.dictionary["colorSpace"] as? Data, original.profile)
            let actual = try remoteImage(data, options: options)
            XCTAssertEqual(actual.width, 65); XCTAssertEqual(actual.height, 37); XCTAssertEqual(actual.bitsPerComponent, 8); XCTAssertEqual(actual.bitsPerPixel, 32)
            XCTAssertEqual(actual.alphaInfo, .premultipliedFirst); XCTAssertEqual(actual.bitmapInfo, CGBitmapInfo(rawValue: ImageDecodeLimits.bitmapInfo))
            XCTAssertEqual(actual.bytesPerRow, ImageDecodeLimits.bytesPerRow(width: actual.width)); XCTAssertEqual(actual.bytesPerRow % 64, 0)
            XCTAssertTrue(CFEqual(try XCTUnwrap(actual.colorSpace), original.colorSpace))
            let pixels = try pixelRows(actual)
            XCTAssertEqual(pixels, try pixelRows(reference(data, options: options)))
            XCTAssertTrue(stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] > 0 && pixels[$0] < 255 })
        }

        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3)), srgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        for invalid: CGFloat in [0, .nan, .infinity, CGFloat(ImageDecodeLimits.maximumSide + 1)] { XCTAssertNil(ImageDecodeOptions(displayThumbnail: invalid, colorSpace: p3)) }
        XCTAssertNil(ImageDecodeOptions(displayThumbnail: 64, colorSpace: CGColorSpaceCreateDeviceGray()))
        let srgbOpt = try XCTUnwrap(ImageDecodeOptions(displayThumbnail: 64.7, colorSpace: ImageDecodeLimits.colorSpace))
        XCTAssertNil(srgbOpt.displayColorSpace); XCTAssertEqual(srgbOpt.maxPixelSize, 64); XCTAssertTrue(srgbOpt.thumbnail && srgbOpt.transform)
        let p3Opt = try XCTUnwrap(ImageDecodeOptions(displayThumbnail: 65, colorSpace: p3))
        XCTAssertTrue(CFEqual(try XCTUnwrap(p3Opt.displayColorSpace).colorSpace, p3))

        let jpeg = try makeEncodedImage("public.jpeg", width: 65, height: 37, space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue, red: 0.9, green: 0.25, blue: 0.1, frameProperties: [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        let viewer = try remoteImage(jpeg, options: p3Opt), window = try remoteImage(jpeg, options: srgbOpt)
        XCTAssertEqual(viewer.alphaInfo, .noneSkipFirst); XCTAssertTrue(CFEqual(try XCTUnwrap(viewer.colorSpace), p3))
        XCTAssertEqual(try pixelRows(viewer), try pixelRows(reference(jpeg, options: p3Opt)))
        XCTAssertEqual(window.alphaInfo, .noneSkipFirst); XCTAssertTrue(CFEqual(try XCTUnwrap(window.colorSpace), ImageDecodeLimits.colorSpace))
        XCTAssertNotEqual(try pixelRows(viewer), try pixelRows(window))

        for sourceName in [CGColorSpace.displayP3, CGColorSpace.adobeRGB1998, CGColorSpace.sRGB] {
            let space = try XCTUnwrap(CGColorSpace(name: sourceName))
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 96, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            for (i, c) in ([[1, 0, 0, 1], [0, 1, 0, 1], [0, 0, 1, 1], [0.95, 0.85, 0.1, 1], [0.1, 0.12, 0.15, 1], [0.5, 0.5, 0.5, 1]] as [[CGFloat]]).enumerated() {
                ctx.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: c))); ctx.fill(CGRect(x: i * 16, y: 0, width: 16, height: 64))
            }
            let encoded = NSMutableData()
            let dest = try XCTUnwrap(CGImageDestinationCreateWithData(encoded, "public.jpeg" as CFString, 1, nil))
            CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
            for outputName in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
                let opt = try displayOptions(outputName)
                let actual = try pixelRows(remoteImage(encoded as Data, options: opt)), expected = try pixelRows(reference(encoded as Data, options: opt))
                XCTAssertEqual(actual.count, expected.count)
                XCTAssertLessThanOrEqual(actual.indices.reduce(0) { max($0, abs(Int(actual[$1]) - Int(expected[$1]))) }, 2)
                XCTAssertTrue(stride(from: 3, to: actual.count, by: 4).allSatisfy { actual[$0] == 255 })
            }
        }
        func opaque(bits: Int, space: CGColorSpace) throws -> CGImage {
            let info = bits == 8 ? CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
            return try makeBitmap(width: 8, height: 8, space: space, bitsPerComponent: bits, bitmapInfo: info, red: 0.2, green: 0.6, blue: 0.9)
        }
        XCTAssertNotNil(ImageDecodeDisplayConversion.converter(source: try opaque(bits: 8, space: p3), destination: srgb))
        XCTAssertNil(ImageDecodeDisplayConversion.converter(source: try opaque(bits: 16, space: p3), destination: srgb))
        if #available(macOS 11.0, *), let pq = CGColorSpace(name: CGColorSpace.displayP3_PQ) {
            XCTAssertNil(ImageDecodeDisplayConversion.converter(source: try opaque(bits: 8, space: pq), destination: srgb))
        }
    }

    func testCacheDisplaySeparationLargeProfileAndSourceRGBTransport() throws {
        let data = try fixture()
        let srgbOpt = try displayOptions(CGColorSpace.sRGB), p3Opt = try displayOptions(CGColorSpace.displayP3)
        let srgb = try remoteImage(data, options: srgbOpt)
        XCTAssertNil(client.decodeSynchronously(data, options: p3Opt))
        let p3 = try remoteImage(data, options: p3Opt)
        let cachedSRGB = try XCTUnwrap(client.decodeSynchronously(data, options: srgbOpt)?.image)
        let cachedP3 = try XCTUnwrap(client.decodeSynchronously(data, options: p3Opt)?.image)
        XCTAssertTrue(CFEqual(try XCTUnwrap(cachedSRGB.colorSpace), try XCTUnwrap(srgbOpt.displayColorSpace).colorSpace))
        XCTAssertTrue(CFEqual(try XCTUnwrap(cachedP3.colorSpace), try XCTUnwrap(p3Opt.displayColorSpace).colorSpace))
        XCTAssertEqual(try pixelRows(cachedSRGB), try pixelRows(srgb)); XCTAssertEqual(try pixelRows(cachedP3), try pixelRows(p3)); XCTAssertNotEqual(try pixelRows(srgb), try pixelRows(p3))

        let defaultSRGB = try remoteImage(data, options: ImageDecodeOptions(maxPixelSize: 65))
        let preserved = try XCTUnwrap(isolatedCGImage(data: data, maxPixelSize: 65, client: client, displayColorSpace: .displayP3))
        let thumbnail = try XCTUnwrap(isolatedCGImage(data: data, maxPixelSize: 65, client: client))
        XCTAssertTrue(CFEqual(try XCTUnwrap(preserved.colorSpace), ImageDecodeColorSpace.displayP3.colorSpace))
        XCTAssertTrue(CFEqual(try XCTUnwrap(thumbnail.colorSpace), ImageDecodeLimits.colorSpace))
        XCTAssertEqual(try pixelRows(preserved), try pixelRows(p3)); XCTAssertEqual(try pixelRows(thumbnail), try pixelRows(defaultSRGB))
        XCTAssertEqual(thumbnail.bitsPerComponent, 8); XCTAssertEqual(thumbnail.bitmapInfo.rawValue, ImageDecodeLimits.bitmapInfo)

        var profile = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)?.copyICCData()) as Data
        profile.count = ImageDecodeLimits.maximumMainThreadLookupBytes + 4
        let len = UInt32(profile.count)
        profile.replaceSubrange(0 ..< 4, with: [UInt8(len >> 24), UInt8((len >> 16) & 255), UInt8((len >> 8) & 255), UInt8(len & 255)])
        profile.replaceSubrange(84 ..< 100, with: Data(count: 16))
        var largeOpt = ImageDecodeOptions(maxPixelSize: 65); largeOpt.displayColorSpace = try XCTUnwrap(ImageDecodeColorSpace(iccData: profile))
        var padded = data; padded.append(Data(count: ImageDecodeLimits.maximumMainThreadLookupBytes))
        let largeImg = try remoteImage(padded, options: largeOpt)
        XCTAssertTrue(Thread.isMainThread); XCTAssertNil(client.decodeSynchronously(padded, options: largeOpt))
        let client = self.client!
        onBackground(timeout: 5) {
            let lookup = ImageDecodeCacheLookup.perform { client.decodeSynchronously(padded, options: largeOpt) }
            XCTAssertFalse(lookup.missed); XCTAssertTrue(lookup.value?.image === largeImg)
        }

        for name in [CGColorSpace.adobeRGB1998, CGColorSpace.itur_2020, CGColorSpace.displayP3] {
            let src = try fixture(name), opt = preserveOptions()
            let actual = try remoteImage(src, options: opt), expected = try reference(src, options: opt)
            XCTAssertTrue(CFEqual(try XCTUnwrap(actual.colorSpace), try XCTUnwrap(expected.colorSpace)))
            XCTAssertEqual(try pixelRows(actual), try pixelRows(expected))
            XCTAssertEqual(try pixelRows(try XCTUnwrap(isolatedCGImage(data: src, maxPixelSize: 65, client: client, preservingSourceColorSpace: true))), try pixelRows(expected))
            XCTAssertNotEqual(try pixelRows(actual), try pixelRows(remoteImage(src, options: ImageDecodeOptions(maxPixelSize: 65))))
            if name != CGColorSpace.displayP3 {
                XCTAssertNotEqual(try pixelRows(actual), try pixelRows(remoteImage(src, options: try displayOptions(CGColorSpace.displayP3))))
                XCTAssertFalse(CFEqual(try XCTUnwrap(actual.colorSpace), ImageDecodeColorSpace.displayP3.colorSpace))
            }
        }
        let romm = try fixture(CGColorSpace.rommrgb, depth: 16)
        let linear = try remoteImage(romm, options: preserveOptions())
        XCTAssertTrue(CFEqual(try XCTUnwrap(linear.colorSpace), try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))))
        XCTAssertTrue(linear.bitmapInfo.contains(.floatComponents)); XCTAssertEqual(linear.bitsPerComponent, 16)
        XCTAssertEqual(try pixelRows(linear), try pixelRows(reference(romm, options: preserveOptions())))
        let probe = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 32, bytesPerRow: 16, space: linear.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        probe.draw(try XCTUnwrap(linear.cropping(to: CGRect(x: 32, y: 0, width: 32, height: 37))), in: CGRect(x: 0, y: 0, width: 1, height: 1))
        var components = [Float](repeating: 0, count: 4)
        let bytes = try XCTUnwrap(probe.makeImage()?.dataProvider?.data) as NSData
        XCTAssertEqual(bytes.length, 16); bytes.getBytes(&components, length: 16)
        XCTAssertLessThan(components[0], 0); XCTAssertGreaterThan(components[1], 1)
    }

    func testReplyValidationRejectsMalformedColorSpacesBitDepthOpacityAndRows() throws {
        let gray = try XCTUnwrap(CGColorSpace(name: CGColorSpace.genericGrayGamma2_2))
        XCTAssertNil(ImageDecodeColorSpace(gray))
        let grayProfile = try XCTUnwrap(gray.copyICCData()) as Data
        for profile in [Data(), Data([1, 2, 3]), grayProfile, Data(count: ImageDecodeLimits.maximumColorSpaceBytes + 1), "sRGB"] as [Any] {
            let dict = ImageDecodeOptions().dictionary.mutableCopy() as! NSMutableDictionary; dict["colorSpace"] = profile
            XCTAssertNil(DecodeOptions(dict))
            if let data = profile as? Data { XCTAssertNil(ImageDecodeColorSpace(iccData: data)) }
        }

        let displayOpt = try displayOptions(CGColorSpace.displayP3), p3Profile = try XCTUnwrap(displayOpt.displayColorSpace)
        let displayOut = try XCTUnwrap(ImageDecodeEngine.decode(try fixture(), options: displayOpt))
        XCTAssertNotNil(ImageDecodeResult(surface: displayOut.0, pixels: displayOut.1, metadata: displayOut.2, displayColorSpace: p3Profile))
        XCTAssertNil(ImageDecodeResult(surface: displayOut.0, pixels: displayOut.1, metadata: displayOut.2))
        let srgbProfile = try XCTUnwrap(try displayOptions(CGColorSpace.sRGB).displayColorSpace).profile
        for badColor: Any? in [nil, srgbProfile, "invalid"] {
            let meta = displayOut.2.mutableCopy() as! NSMutableDictionary
            if let badColor { meta["colorSpace"] = badColor } else { meta.removeObject(forKey: "colorSpace") }
            XCTAssertNil(ImageDecodeResult(surface: displayOut.0, pixels: displayOut.1, metadata: meta, displayColorSpace: p3Profile))
        }

        let bitOut = try XCTUnwrap(ImageDecodeEngine.decode(try fixture(), options: preserveOptions(bitDepth: true)))
        XCTAssertNil(ImageDecodeResult(surface: bitOut.0, pixels: bitOut.1, metadata: bitOut.2, preserveSourceColorSpace: true))
        let bitMeta = bitOut.2.mutableCopy() as! NSMutableDictionary
        for opaque in [false, true] {
            bitMeta["opaque"] = opaque
            let img = try XCTUnwrap(ImageDecodeResult(surface: bitOut.0, pixels: bitOut.1, metadata: bitMeta, preserveSourceColorSpace: true, preserveSourceBitDepth: true)?.image)
            XCTAssertEqual(img.alphaInfo, opaque ? .noneSkipFirst : .premultipliedFirst); XCTAssertEqual(img.bitsPerComponent, 8); XCTAssertEqual(img.colorSpace?.name, CGColorSpace.displayP3)
        }
        for invalid in [-1, 0, 16, 32, 8.5, true, "8"] as [Any] {
            bitMeta["sourceBitsPerComponent"] = invalid
            XCTAssertNil(ImageDecodeResult(surface: bitOut.0, pixels: bitOut.1, metadata: bitMeta, preserveSourceColorSpace: true, preserveSourceBitDepth: true))
        }
        bitMeta["sourceBitsPerComponent"] = 8; bitMeta["namedColorSpace"] = ImageDecodeNamedColorSpace.extendedLinearSRGB.rawValue
        XCTAssertNil(ImageDecodeResult(surface: bitOut.0, pixels: bitOut.1, metadata: bitMeta, preserveSourceColorSpace: true, preserveSourceBitDepth: true))

        let pixels = Data(count: ImageDecodeLimits.bytesPerRow(width: 16) * 16)
        XCTAssertEqual(ImageDecodeResult(surface: nil, pixels: pixels, metadata: baseMetadata as NSDictionary)?.image?.alphaInfo, .premultipliedFirst)
        for badOpaque in ["true", 1, 0, -1, 1.5, NSNull(), Data([1])] as [Any] {
            var meta = baseMetadata; meta["opaque"] = badOpaque
            XCTAssertNil(ImageDecodeResult(surface: nil, pixels: pixels, metadata: meta as NSDictionary))
        }

        for depth in [8, 16] {
            let wideOut = try XCTUnwrap(ImageDecodeEngine.decode(try fixture(CGColorSpace.itur_2020, depth: depth), options: preserveOptions()))
            XCTAssertNil(wideOut.0)
            let image = try XCTUnwrap(ImageDecodeResult(surface: nil, pixels: wideOut.1, metadata: wideOut.2, preserveSourceColorSpace: true)?.image)
            XCTAssertEqual(image.bitsPerComponent, 16); XCTAssertEqual(image.bitsPerPixel, 64); XCTAssertEqual(image.bytesPerRow % 64, 0); XCTAssertEqual(image.alphaInfo, .premultipliedLast)
            for badRow in [image.width * 4, image.bytesPerRow + 4] {
                let meta = wideOut.2.mutableCopy() as! NSMutableDictionary; meta["rowBytes"] = badRow
                XCTAssertNil(ImageDecodeResult(surface: nil, pixels: wideOut.1, metadata: meta, preserveSourceColorSpace: true))
            }
        }
    }

    func testSourceSpaceReplyRejectsMissingUnknownAndICCValues() throws {
        var sourceOpt = preserveOptions()
        let adobeOut = try XCTUnwrap(ImageDecodeEngine.decode(try fixture(CGColorSpace.adobeRGB1998), options: sourceOpt))
        XCTAssertEqual(ImageDecodeResult(surface: adobeOut.0, pixels: adobeOut.1, metadata: adobeOut.2, preserveSourceColorSpace: true)?.image?.colorSpace?.name, CGColorSpace.adobeRGB1998)
        XCTAssertNil(ImageDecodeResult(surface: adobeOut.0, pixels: adobeOut.1, metadata: adobeOut.2))
        XCTAssertNil(adobeOut.2["colorSpace"]); XCTAssertNotNil(adobeOut.2["namedColorSpace"] as? Int)
        for invalid: Any? in [nil, 0, -1, 6, 1.5, Data([1, 2, 3]), "invalid"] {
            let meta = adobeOut.2.mutableCopy() as! NSMutableDictionary
            if let invalid { meta["namedColorSpace"] = invalid } else { meta.removeObject(forKey: "namedColorSpace") }
            XCTAssertNil(ImageDecodeResult(surface: adobeOut.0, pixels: adobeOut.1, metadata: meta, preserveSourceColorSpace: true))
        }
        let iccMeta = adobeOut.2.mutableCopy() as! NSMutableDictionary
        iccMeta.removeObject(forKey: "namedColorSpace"); iccMeta["colorSpace"] = try XCTUnwrap(CGColorSpace(name: CGColorSpace.itur_2020)?.copyICCData()) as Data
        XCTAssertNil(ImageDecodeResult(surface: adobeOut.0, pixels: adobeOut.1, metadata: iccMeta, preserveSourceColorSpace: true))
        sourceOpt.displayColorSpace = .displayP3
        XCTAssertNil(DecodeOptions(sourceOpt.dictionary))
        XCTAssertNil(ImageDecodeResult(surface: adobeOut.0, pixels: adobeOut.1, metadata: adobeOut.2, displayColorSpace: .displayP3, preserveSourceColorSpace: true))
    }

    func testOpacityPreservationSVGWorkingSetSurfacesAndThumbnailLimits() throws {
        let jpeg = try makeEncodedImage("public.jpeg", width: 48, height: 32, red: 0.2, green: 0.5, blue: 0.8)
        var display = ImageDecodeOptions(maxPixelSize: 24); display.displayColorSpace = try XCTUnwrap(ImageDecodeColorSpace(CGColorSpace(name: CGColorSpace.displayP3)!))
        var source = ImageDecodeOptions(maxPixelSize: 24); source.preserveSourceColorSpace = true
        for options in [ImageDecodeOptions(maxPixelSize: 24), display, source] {
            let output = try XCTUnwrap(ImageDecodeEngine.decode(jpeg, options: options))
            let image = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2, displayColorSpace: options.displayColorSpace, preserveSourceColorSpace: options.preserveSourceColorSpace)?.image)
            XCTAssertEqual(image.alphaInfo, .noneSkipFirst); XCTAssertEqual(output.2["opaque"] as? Bool, true); XCTAssertEqual(image.width, 24); XCTAssertEqual(image.height, 16)
        }
        let png = try makeEncodedImage("public.png", width: 48, height: 32, red: 0.2, green: 0.5, blue: 0.8, alpha: 0.5)
        let trans = try XCTUnwrap(ImageDecodeEngine.decode(png))
        let transImg = try XCTUnwrap(ImageDecodeResult(surface: trans.0, pixels: trans.1, metadata: trans.2)?.image)
        XCTAssertEqual(transImg.alphaInfo, .premultipliedFirst); XCTAssertEqual(trans.2["opaque"] as? Bool, false)
        XCTAssertEqual(try XCTUnwrap(transImg.dataProvider?.data as Data?)[3], 128)

        for named in ImageDecodeNamedColorSpace.allCases {
            for opaque in [false, true] {
                var meta = baseMetadata; let rowBytes = ImageDecodeLimits.bytesPerRow(width: 16, bytesPerPixel: named.bytesPerPixel)
                meta["rowBytes"] = rowBytes; meta["namedColorSpace"] = named.rawValue; meta["opaque"] = opaque
                let image = try XCTUnwrap(ImageDecodeResult(surface: nil, pixels: Data(repeating: 255, count: rowBytes * 16), metadata: meta as NSDictionary, preserveSourceColorSpace: true)?.image)
                XCTAssertEqual(image.alphaInfo, opaque ? (named == .sRGB ? .noneSkipFirst : .noneSkipLast) : (named == .sRGB ? .premultipliedFirst : .premultipliedLast))
                XCTAssertEqual(image.bitsPerComponent, named.bitsPerComponent); XCTAssertEqual(image.bitmapInfo.contains(.floatComponents), named == .extendedLinearSRGB)
            }
        }
        let rowBytes = ImageDecodeLimits.bytesPerRow(width: 16)
        if let surface = IOSurface(properties: [.width: 16, .height: 16, .bytesPerElement: 4, .bytesPerRow: rowBytes, .pixelFormat: 0x42475241]), surface.lock(options: [], seed: nil) == kIOReturnSuccess {
            XCTAssertTrue(SurfaceBytes.write(Data(repeating: 255, count: surface.allocationSize), to: surface, at: 0))
            surface.unlock(options: [], seed: nil)
            for opaque in [false, true] {
                var meta = baseMetadata; meta["opaque"] = opaque
                XCTAssertEqual(try XCTUnwrap(ImageDecodeResult(surface: surface, metadata: meta as NSDictionary)?.image).alphaInfo, opaque ? .noneSkipFirst : .premultipliedFirst)
            }
        }

        let svg = Data("<svg width=\"64\" height=\"64\"><path fill=\"#00ff00\" d=\"M0 0h64v64H0z\"/></svg>".utf8)
        var svgOpt = ImageDecodeOptions(maxPixelSize: 64, format: .svg); svgOpt.size = CGSize(width: 64, height: 64); svgOpt.preserveSourceColorSpace = true
        let required = svg.count + ImageDecodeWorkingSet.svgParserBytes(inputBytes: svg.count) * 2 + 64 * 64 * 24
        let competing = ImageDecodeWorkingSet(); try competing.reserve(ImageDecodeWorkingSet.maximumBytes - required + 1)
        XCTAssertEqual(try XCTUnwrap(ImageDecodeEngine.decode(svg, options: svgOpt)).2["status"] as? String, "busy")
        svgOpt.preserveSourceColorSpace = false
        let ordinary = try XCTUnwrap(ImageDecodeEngine.decode(svg, options: svgOpt))
        XCTAssertNotNil(ImageDecodeResult(surface: ordinary.0, pixels: ordinary.1, metadata: ordinary.2)?.image)
        withExtendedLifetime(competing) {}

        for bpp in [4, 8] {
            for (w, h) in [(4097, 4095), (6001, 2795), (2795, 6001), (8192, 8192)] {
                let maxSide = try XCTUnwrap(ImageDecodeLimits.thumbnailMaximum(width: w, height: h, requested: 8192, bytesPerPixel: bpp))
                let smaller = max(1, (min(w, h) * maxSide + max(w, h) - 1) / max(w, h))
                XCTAssertLessThanOrEqual(ImageDecodeLimits.bytesPerRow(width: maxSide, bytesPerPixel: bpp) * smaller, ImageDecodeLimits.maximumOutputBytes)
                XCTAssertLessThanOrEqual(ImageDecodeLimits.bytesPerRow(width: smaller, bytesPerPixel: bpp) * maxSide, ImageDecodeLimits.maximumOutputBytes)
                if bpp == 4 { XCTAssertEqual(ImageDecodeLimits.thumbnailMaximum(width: h, height: w, requested: 8192), maxSide) }
            }
        }
        XCTAssertEqual(ImageDecodeLimits.thumbnailMaximum(width: 65, height: 37, requested: 8192), 65)
        XCTAssertEqual(ImageDecodeLimits.thumbnailMaximum(width: 37, height: 65, requested: 8192), 65)
        XCTAssertEqual(ImageDecodeLimits.thumbnailMaximum(width: 65, height: 37, requested: 32), 32)

        let p3Opt = try displayOptions(CGColorSpace.displayP3), data = try fixture()
        let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: p3Opt))
        guard let surface = output.0 else { throw XCTSkip("IOSurface allocation is unavailable in this execution sandbox") }
        XCTAssertNil(output.1)
        let image = try XCTUnwrap(ImageDecodeResult(surface: surface, metadata: output.2, displayColorSpace: p3Opt.displayColorSpace)?.image)
        XCTAssertEqual(image.bytesPerRow, surface.bytesPerRow)
        XCTAssertTrue(CFEqual(try XCTUnwrap(image.colorSpace), try XCTUnwrap(p3Opt.displayColorSpace).colorSpace))
        XCTAssertEqual(try pixelRows(image), try pixelRows(reference(data, options: p3Opt)))
    }
}

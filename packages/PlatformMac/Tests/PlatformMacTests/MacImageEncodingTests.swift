import AppKit
import ImageIO
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacImageEncodingTests: XCTestCase {
    func testBoxBlurExtendsTheEdgesAndPreservesAlpha() throws {
        guard #available(macOS 10.15, *) else { return }
        let bytes = Data([0, 0, 0, 255, 30, 30, 30, 255, 90, 90, 90, 255])
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        let backend = MacPlatform()
        let cases: [(UInt32, Int, [UInt8])] = [(3, 1, [10, 40, 70]), (3, 3, [27, 40, 53]), (9, 3, [43, 43, 43]),
                                               (15, 1, [38, 44, 50]), (71, 3, [45, 45, 45])]
        for info in [CGImageAlphaInfo.premultipliedLast.rawValue, CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue] {
            let image = try XCTUnwrap(CGImage(width: 3, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 12,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: info),
                                              provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            for (size, iterations, expected) in cases {
                let blurred = try XCTUnwrap(backend.boxBlurredImage(image, boxSize: size, iterations: iterations))
                let pixels = try XCTUnwrap(blurred.dataProvider?.data as Data?)
                XCTAssertEqual(Array(pixels.prefix(12)), expected.flatMap { [$0, $0, $0, 255] })
            }
            XCTAssertNil(backend.boxBlurredImage(image, boxSize: 2, iterations: 1))
            XCTAssertNil(backend.boxBlurredImage(image, boxSize: 3, iterations: -1))
        }
    }

    func testPhotosAreWrittenOnWhiteAndWithoutAProfile() throws {
        let width = 37, height = 21, services = MacPlatform.makePlatformServices()
        var bytes: [UInt8] = []
        for pixel in 0 ..< width * height { bytes += [UInt8(pixel % 251), UInt8(pixel * 3 % 241), UInt8(pixel * 7 % 239), 255] }
        let photo = try XCTUnwrap(straightRGBA(width: width, height: height, bytes: Data(bytes)))
        for quality: Float in [0.2, 0.75, 1] {
            let expected = PlatformPhotoJPEG.encode(width: width, height: height, quality: quality, layout: .premultipliedRGBA) {
                Array(bytes[$0.lowerBound * width * 4 ..< $0.upperBound * width * 4])
            }
            XCTAssertEqual(try XCTUnwrap(services.jpegData(photo, quality: quality)), expected)
            XCTAssertEqual(services.jpegData(photo, quality: quality, preservingColorProfile: false), expected)
        }
        let clear = try XCTUnwrap(straightRGBA(width: 9, height: 9, bytes: Data(count: 324)))
        let white = try XCTUnwrap(straightRGBA(width: 9, height: 9, bytes: Data(repeating: 255, count: 324)))
        XCTAssertEqual(try XCTUnwrap(services.jpegData(clear, quality: 0.8)), services.jpegData(white, quality: 0.8))
        XCTAssertNil(services.jpegData(NSObject(), quality: 1))
    }

    func testImageIOEncodesWhatThePhotoWriterRefuses() throws {
        let services = MacPlatform.makePlatformServices()
        let wide = try XCTUnwrap(straightRGBA(width: 65_501, height: 1, bytes: Data(repeating: 255, count: 262_004)))
        let encoded = try XCTUnwrap(services.jpegData(wide, quality: 0.2))
        XCTAssertEqual(Array(encoded.prefix(2)), [0xFF, 0xD8])
        XCTAssertEqual(try XCTUnwrap(NSBitmapImageRep(data: encoded)).pixelsWide, 65_501)
    }

    func testAJPEGInFullSizeIsTheOneImageIOWritesForItsQuality() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0.4, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 5, height: 4))
        let image = try XCTUnwrap(context.makeImage()), services = MacPlatform.makePlatformServices()
        for quality in [0.8, 0.9] as [Double] {
            let expected = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(expected, "public.jpeg" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            XCTAssertEqual(services.jpegData(image, quality: quality, maximumPixelSize: nil), expected as Data)
        }
        XCTAssertNil(services.jpegData(NSObject(), quality: 0.8, maximumPixelSize: nil))
    }

    func testPngDataEncodesCGImageAndRejectsOtherObjects() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage()), services = MacPlatform.makePlatformServices()
        let encoded = try XCTUnwrap(services.pngData(image))
        XCTAssertEqual(Array(encoded.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: encoded))
        XCTAssertEqual([decoded.pixelsWide, decoded.pixelsHigh], [8, 4])
        XCTAssertNil(services.pngData(NSObject()))
        XCTAssertNil(Platform.headless().pngData(image))
    }

    func testImageDataEncodesRequestedTypesAndRejectsOtherObjects() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage()), services = MacPlatform.makePlatformServices()
        let png = try XCTUnwrap(services.imageData(image, typeIdentifier: "public.png"))
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let pngRep = try XCTUnwrap(NSBitmapImageRep(data: png))
        XCTAssertEqual([pngRep.pixelsWide, pngRep.pixelsHigh], [8, 4])
        let tiff = try XCTUnwrap(services.imageData(image, typeIdentifier: "public.tiff"))
        let tiffRep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        XCTAssertEqual([tiffRep.pixelsWide, tiffRep.pixelsHigh], [8, 4])
        XCTAssertNil(services.imageData(NSObject(), typeIdentifier: "public.png"))
        XCTAssertNil(Platform.headless().imageData(image, typeIdentifier: "public.png"))
    }

    @MainActor
    func testFrozenBitmapRetainsItsStrideScaleAndNativeImageWhenInstalled() throws {
        _ = NSApplication.shared
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 64,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.1, green: 0.7, blue: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 6))
        let image = NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: CGSize(width: 4, height: 3))
        let snapshot = try XCTUnwrap(image.frozenBitmap)
        let native = try XCTUnwrap(snapshot.image.cgImage)
        XCTAssertEqual(snapshot.size, image.size)
        XCTAssertEqual(snapshot.byteCount, native.bytesPerRow * native.height)
        XCTAssertEqual(snapshot.image.scale, CGFloat(native.width) / image.size.width)
        XCTAssertNil(NSImage(size: .zero).frozenBitmap)
        let target = CALayer(), stale = CALayer()
        target.addSublayer(stale)
        snapshot.install(in: target)
        let tile = try XCTUnwrap(target.sublayers?.first)
        XCTAssertNil(stale.superlayer)
        XCTAssertEqual(target.sublayers?.count, 1)
        XCTAssertEqual(tile.frame, CGRect(origin: .zero, size: image.size))
        XCTAssertEqual(tile.contentsScale, snapshot.image.scale)
        XCTAssertEqual(tile.anchorPoint, .zero)
        XCTAssertEqual(tile.contentsGravity, .topLeft)
        XCTAssertTrue((tile.contents as AnyObject?) === native)
        snapshot.install(in: target)
        XCTAssertNil(tile.superlayer)
        XCTAssertEqual(target.sublayers?.count, 1)
    }
    func testWallpaperJPEGKeepsItsDisplayP3Profile() throws {
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try XCTUnwrap(CGContext(data: nil, width: 180, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                                               space: p3, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 0.1, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 180, height: 90))
        let image = try XCTUnwrap(context.makeImage()), services = MacPlatform.makePlatformServices()
        let bitmap = try XCTUnwrap(services.image(image))
        let data = try XCTUnwrap(services.jpegData(bitmap.storage.identity, quality: 0.7, preservingColorProfile: true))
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: data)?.cgImage)
        XCTAssertEqual([decoded.width, decoded.height], [180, 90])
        XCTAssertNotNil(data.range(of: Data("ICC_PROFILE\0".utf8)))
        XCTAssertEqual(decoded.colorSpace?.name, p3.name)
        XCTAssertNil(try XCTUnwrap(services.jpegData(image, quality: 0.7)).range(of: Data("ICC_PROFILE\0".utf8)))

        let preview = try XCTUnwrap(services.jpegData(image, quality: 0.1, maximumPixelSize: 90))
        XCTAssertEqual(Array(preview.prefix(2)), [0xFF, 0xD8])
        let thumbnail = try XCTUnwrap(NSBitmapImageRep(data: preview)?.cgImage)
        XCTAssertEqual([thumbnail.width, thumbnail.height], [90, 45])
        XCTAssertNotNil(preview.range(of: Data("ICC_PROFILE\0".utf8)))
        XCTAssertEqual(thumbnail.colorSpace?.name, p3.name)
        for quality in [-0.1, 1.1, .nan, .infinity, -.infinity] as [Double] {
            XCTAssertNil(services.jpegData(image, quality: quality, maximumPixelSize: 90))
        }
        for size in [0, -1] {
            XCTAssertNil(services.jpegData(image, quality: 0.1, maximumPixelSize: size))
        }
        XCTAssertNil(services.jpegData(NSObject(), quality: 0.1, maximumPixelSize: 90))
    }

    func testPNGKeepsEveryPixelAndRefusesOtherObjects() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let services = MacPlatform.makePlatformServices()
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(services.pngData(try XCTUnwrap(context.makeImage())))))
        XCTAssertEqual([decoded.pixelsWide, decoded.pixelsHigh], [8, 4])
        XCTAssertEqual([decoded.colorAt(x: 1, y: 1)?.alphaComponent, decoded.colorAt(x: 6, y: 1)?.alphaComponent], [1, 0])
        XCTAssertNil(services.pngData(NSObject()))
    }

    func testNativeImagesPassThroughPortableOnes() throws {
        let services = MacPlatform.makePlatformServices(), red = Data([255, 0, 0, 255])
        let image = try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: PlatformPixels(premultipliedRGBA: red)))
        let native = try XCTUnwrap(services.nativeImage(image, as: CGImage.self))
        XCTAssertEqual([native.width, native.height], [1, 1])
        XCTAssertEqual(services.image(native)?.pixels?.premultipliedRGBA, red)
        XCTAssertNil(services.image(NSObject()))
    }
}

private func straightRGBA(width: Int, height: Int, bytes: Data) -> CGImage? {
    CGDataProvider(data: bytes as CFData).flatMap {
        CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

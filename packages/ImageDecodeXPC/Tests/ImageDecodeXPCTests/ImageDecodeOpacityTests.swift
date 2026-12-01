import XCTest
import CoreGraphics
import ImageIO
import IOSurface
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

final class ImageDecodeOpacityTests: XCTestCase {
    private func fixture(_ type: String, alpha: CGFloat = 1) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 48, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: alpha))
        context.fill(CGRect(x: 0, y: 0, width: 48, height: 32))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private var metadata: [String: Any] {
        ["width": 16, "height": 16, "count": 1, "orientation": 1, "pixelWidth": 16, "pixelHeight": 16, "rowBytes": ImageDecodeLimits.bytesPerRow(width: 16), "properties": [:]]
    }

    func testJPEGPreservesOpacityAcrossDefaultDisplayAndSourceColorOutputs() throws {
        let data = try fixture("public.jpeg")
        var display = ImageDecodeOptions(maxPixelSize: 24)
        display.displayColorSpace = try XCTUnwrap(ImageDecodeColorSpace(CGColorSpace(name: CGColorSpace.displayP3)!))
        var source = ImageDecodeOptions(maxPixelSize: 24)
        source.preserveSourceColorSpace = true
        for options in [ImageDecodeOptions(maxPixelSize: 24), display, source] {
            let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options))
            let image = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2, displayColorSpace: options.displayColorSpace, preserveSourceColorSpace: options.preserveSourceColorSpace)?.image)
            XCTAssertEqual(image.alphaInfo, .noneSkipFirst)
            XCTAssertEqual(output.2["opaque"] as? Bool, true)
            XCTAssertEqual(image.width, 24)
            XCTAssertEqual(image.height, 16)
        }
    }

    func testTransparentPNGKeepsPremultipliedPixels() throws {
        let output = try XCTUnwrap(ImageDecodeEngine.decode(try fixture("public.png", alpha: 0.5)))
        let image = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2)?.image)
        XCTAssertEqual(image.alphaInfo, .premultipliedFirst)
        XCTAssertEqual(output.2["opaque"] as? Bool, false)
        let bytes = try XCTUnwrap(image.dataProvider?.data as Data?)
        XCTAssertEqual(bytes[3], 128)
    }

    func testByteRepliesPreserveOpacityForEveryNamedChannelLayout() throws {
        for named in ImageDecodeNamedColorSpace.allCases {
            for opaque in [false, true] {
                var metadata = self.metadata
                let rowBytes = ImageDecodeLimits.bytesPerRow(width: 16, bytesPerPixel: named.bytesPerPixel)
                metadata["rowBytes"] = rowBytes
                metadata["namedColorSpace"] = named.rawValue
                metadata["opaque"] = opaque
                let image = try XCTUnwrap(ImageDecodeResult(surface: nil, pixels: Data(repeating: 255, count: rowBytes * 16), metadata: metadata as NSDictionary, preserveSourceColorSpace: true)?.image)
                XCTAssertEqual(image.alphaInfo, opaque ? (named == .sRGB ? .noneSkipFirst : .noneSkipLast) : (named == .sRGB ? .premultipliedFirst : .premultipliedLast))
                XCTAssertEqual(image.bitsPerComponent, named.bitsPerComponent)
                XCTAssertEqual(image.bitmapInfo.contains(.floatComponents), named == .extendedLinearSRGB)
            }
        }
    }

    func testMalformedOpacityIsRejectedAndMissingOpacityDefaultsToAlpha() throws {
        let pixels = Data(count: ImageDecodeLimits.bytesPerRow(width: 16) * 16)
        XCTAssertEqual(ImageDecodeResult(surface: nil, pixels: pixels, metadata: metadata as NSDictionary)?.image?.alphaInfo, .premultipliedFirst)
        for value: Any in ["true", 1, 0, -1, 1.5, NSNull(), Data([1])] {
            var metadata = self.metadata
            metadata["opaque"] = value
            XCTAssertNil(ImageDecodeResult(surface: nil, pixels: pixels, metadata: metadata as NSDictionary))
        }
    }

    func testSurfaceRepliesPreserveOpaqueAndTransparentTags() throws {
        let rowBytes = ImageDecodeLimits.bytesPerRow(width: 16)
        guard let surface = IOSurface(properties: [.width: 16, .height: 16, .bytesPerElement: 4, .bytesPerRow: rowBytes, .pixelFormat: 0x42475241]), surface.lock(options: [], seed: nil) == kIOReturnSuccess else {
            throw XCTSkip("IOSurface allocation unavailable")
        }
        memset(surface.baseAddress, 255, surface.allocationSize)
        surface.unlock(options: [], seed: nil)
        for opaque in [false, true] {
            var metadata = self.metadata
            metadata["opaque"] = opaque
            let image = try XCTUnwrap(ImageDecodeResult(surface: surface, metadata: metadata as NSDictionary)?.image)
            XCTAssertEqual(image.alphaInfo, opaque ? .noneSkipFirst : .premultipliedFirst)
        }
    }
}

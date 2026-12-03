import XCTest
import AppKit
import ImageIO
import ImageDecodeXPC
import ImageDecodeServer
@testable import TGUIKit
@testable import LoomNative

final class ImageDownsamplingTests: XCTestCase {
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
        service = nil
        listener = nil
    }

    private func downsample(_ path: String, maximum: CGFloat) -> NSImage? {
        let done = expectation(description: "Remote downsampling")
        let client = self.client!
        var image: NSImage?
        DispatchQueue.global(qos: .userInitiated).async {
            image = downsampledImage(contentsOfFile: path, maxPixelSize: maximum, client: client)
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
        return image
    }


    private func writePNG(width: Int, height: Int, colorSpace: CGColorSpace = CGColorSpaceCreateDeviceRGB(), fillColor: CGColor = NSColor.red.cgColor) -> String {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(fillColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = ctx.makeImage()!
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("downsample-\(width)x\(height)-\(UUID().uuidString).png")
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url.path
    }

    private func pixels(_ image: NSImage?) -> (width: Int, height: Int)? {
        guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return (cg.width, cg.height)
    }

    func testDownsamplesOversizedImageToCap() {
        let path = writePNG(width: 4000, height: 6000)
        defer { try? FileManager.default.removeItem(atPath: path) }
        let image = downsample(path, maximum: 3160)
        guard let size = pixels(image) else { return XCTFail("no image") }
        XCTAssertLessThanOrEqual(max(size.width, size.height), 3160)
        XCTAssertGreaterThan(max(size.width, size.height), 3156, "should cap near maxPixelSize, not a tiny thumbnail")
        XCTAssertEqual(Double(size.width) / Double(size.height), 4000.0 / 6000.0, accuracy: 0.01, "aspect ratio preserved")
    }

    func testDoesNotUpscaleSmallImage() {
        let path = writePNG(width: 400, height: 800)
        defer { try? FileManager.default.removeItem(atPath: path) }
        let image = downsample(path, maximum: 3160)
        guard let size = pixels(image) else { return XCTFail("no image") }
        XCTAssertEqual(size.width, 400)
        XCTAssertEqual(size.height, 800)
    }

    func testDownsamplingPreservesSourceRGBOutsideDisplayP3() throws {
        let sourceSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.adobeRGB1998))
        let green = try XCTUnwrap(CGColor(colorSpace: sourceSpace, components: [0, 1, 0, 1]))
        let path = writePNG(width: 400, height: 800, colorSpace: sourceSpace, fillColor: green)
        defer { try? FileManager.default.removeItem(atPath: path) }
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        let original = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary))
        let expectedSpace = try XCTUnwrap(original.colorSpace)
        let result = try XCTUnwrap(downsample(path, maximum: 200))
        let image = try XCTUnwrap(result.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(image.width, 100)
        XCTAssertEqual(image.height, 200)
        let actualSpace = try XCTUnwrap(image.colorSpace)
        XCTAssertTrue(CFEqual(actualSpace, try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))))
        XCTAssertEqual(image.bitsPerComponent, 16)
        XCTAssertTrue(image.bitmapInfo.contains(.floatComponents))
        XCTAssertFalse(CFEqual(actualSpace, ImageDecodeColorSpace.displayP3.colorSpace))
        func components(_ image: CGImage, in space: CGColorSpace) throws -> [Float] {
            var values = [Float](repeating: 0, count: 4)
            try values.withUnsafeMutableBytes { bytes in
                let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 32, bytesPerRow: 16, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
                context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return values
        }
        XCTAssertLessThan(try components(image, in: actualSpace)[0], 0)
        let expected = try components(original, in: expectedSpace)
        let actual = try components(image, in: expectedSpace)
        for index in 0 ..< 4 {
            XCTAssertEqual(actual[index], expected[index], accuracy: 0.002)
        }
    }

    func testOrientationPreservesExtendedLinearPixelsWhenKeepingColorSpace() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 3, bitsPerComponent: 16, bytesPerRow: 0, space: space, bitmapInfo: bitmapInfo))
        context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [-0.3, 1.2, 0.5, 1])))
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 3))
        let original = try XCTUnwrap(context.makeImage())
        let orientations: [(ImageOrientation, Bool)] = [(.up, false), (.upMirrored, false), (.down, false), (.downMirrored, false), (.left, true), (.leftMirrored, true), (.right, true), (.rightMirrored, true)]
        for (orientation, swapped) in orientations {
            let image = try XCTUnwrap(original.createMatchingBackingDataWithImage(orienation: orientation, keepColorSpace: true))
            XCTAssertEqual(image.width, swapped ? 3 : 2)
            XCTAssertEqual(image.height, swapped ? 2 : 3)
            XCTAssertEqual(image.bitsPerComponent, 16)
            XCTAssertEqual(image.bitmapInfo.rawValue, bitmapInfo)
            XCTAssertTrue(CFEqual(try XCTUnwrap(image.colorSpace), space))
            var values = [Float](repeating: 0, count: 4)
            try values.withUnsafeMutableBytes { bytes in
                let sample = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 32, bytesPerRow: 16, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
                sample.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            let expected: [Float] = [-0.3, 1.2, 0.5, 1]
            for (actual, expected) in zip(values, expected) {
                XCTAssertEqual(actual, expected, accuracy: 0.001)
            }
            let ordinary = try XCTUnwrap(original.createMatchingBackingDataWithImage(orienation: orientation))
            XCTAssertEqual(ordinary.width, image.width)
            XCTAssertEqual(ordinary.height, image.height)
            XCTAssertEqual(ordinary.bitsPerComponent, 8)
            XCTAssertEqual(ordinary.bitmapInfo.rawValue, CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        }
    }

    func testOrientationStillConvertsNonRGBFloatSourcesToRGB() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearGray))
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 3, bitsPerComponent: 32, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [0.5, 1])))
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 3))
        let original = try XCTUnwrap(context.makeImage())
        for keepColorSpace in [false, true] {
            let image = try XCTUnwrap(original.createMatchingBackingDataWithImage(orienation: .right, keepColorSpace: keepColorSpace))
            XCTAssertEqual(image.width, 3)
            XCTAssertEqual(image.height, 2)
            XCTAssertEqual(image.bitsPerComponent, 8)
            XCTAssertEqual(image.colorSpace?.model, .rgb)
        }
    }

    func testMissingFileReturnsNil() {
        XCTAssertNil(downsampledImage(contentsOfFile: NSTemporaryDirectory() + "no-such-\(UUID().uuidString).png", maxPixelSize: 100))
    }

    func testZeroMaxPixelSizeReturnsNil() {
        let path = writePNG(width: 10, height: 10)
        defer { try? FileManager.default.removeItem(atPath: path) }
        XCTAssertNil(downsampledImage(contentsOfFile: path, maxPixelSize: 0))
    }
}

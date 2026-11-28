import XCTest
import AppKit
import ImageIO
import ImageDecodeXPC
import ImageDecodeServer

__LOCATION__

enum StoryCreationRendering {
__READ_PHOTO__
}

final class ImageImportEditorsTests: XCTestCase {
    private var listener: NSXPCListener!
    private var service: ImageDecodeService!
    private var client: ImageDecodeClient!
    private var temporaryDirectory: URL!

    override func setUp() {
        service = ImageDecodeService()
        service.requiresSandbox = false
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        client = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
        temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        client = nil
        service.invalidateAll()
        listener.invalidate()
        listener = nil
        service = nil
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    private func photo(properties: [CFString: Any] = [:], type: String = "public.jpeg") -> URL {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let bitmap = CGContext(data: nil, width: 640, height: 320, bitsPerComponent: 8, bytesPerRow: 640 * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        bitmap.setFillColor(CGColor(colorSpace: space, components: [0.8, 0.2, 0.5, 1])!)
        bitmap.fill(CGRect(x: 0, y: 0, width: 640, height: 320))
        bitmap.setFillColor(CGColor(colorSpace: space, components: [0.1, 0.7, 0.3, 1])!)
        bitmap.fill(CGRect(x: 0, y: 0, width: 320, height: 160))
        let url = temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, bitmap.makeImage()!, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func visiblePixels(_ image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return pixels
    }

    func testStoryImportMatchesNativeOrientedDimensionsAndColorSpace() {
        let url = photo(properties: [kCGImagePropertyOrientation: 6])
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
        let reference = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 240] as CFDictionary)!
        let done = expectation(description: "story photo")
        DispatchQueue.global().async {
            let image = StoryCreationRendering.readPhoto(url, maximumPixelSize: 240, client: self.client)
            XCTAssertEqual(image?.width, reference.width)
            XCTAssertEqual(image?.height, reference.height)
            XCTAssertEqual(image?.colorSpace?.name, CGColorSpace.displayP3)
            if let image {
                let actual = self.visiblePixels(image)
                let expected = self.visiblePixels(reference)
                XCTAssertEqual(actual.count, expected.count)
                XCTAssertLessThanOrEqual(zip(actual, expected).map { abs(Int($0) - Int($1)) }.max() ?? 0, 2)
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    func testStoryImportPreservesGpsSignsThroughServiceMetadata() {
        let url = photo(properties: [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 33.4, kCGImagePropertyGPSLatitudeRef: "S", kCGImagePropertyGPSLongitude: 70.7, kCGImagePropertyGPSLongitudeRef: "W"]])
        let done = expectation(description: "story location")
        DispatchQueue.global().async {
            let location = StoryCreationSourceLocation.photo(at: url, client: self.client)
            XCTAssertEqual(location?.latitude ?? 0, -33.4, accuracy: 0.0001)
            XCTAssertEqual(location?.longitude ?? 0, -70.7, accuracy: 0.0001)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    func testStoryGpsSurvivesAnOversizedUnrelatedMetadataValue() throws {
        let url = photo(properties: [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 33.4, kCGImagePropertyGPSLatitudeRef: "S", kCGImagePropertyGPSLongitude: 70.7, kCGImagePropertyGPSLongitudeRef: "W"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFImageDescription: String(repeating: "x", count: 2048)]
        ], type: "public.tiff")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        let tiff = try XCTUnwrap(properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any])
        XCTAssertEqual((tiff[kCGImagePropertyTIFFImageDescription as String] as? String)?.count, 2048)
        let done = expectation(description: "partially filtered location")
        DispatchQueue.global().async {
            let location = StoryCreationSourceLocation.photo(at: url, client: self.client)
            XCTAssertEqual(location?.latitude ?? 0, -33.4, accuracy: 0.0001)
            XCTAssertEqual(location?.longitude ?? 0, -70.7, accuracy: 0.0001)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    func testStoryImportDoesNotConnectOrDecodeOnMain() {
        var connections = 0
        let unavailable = ImageDecodeClient {
            connections += 1
            return NSXPCConnection(serviceName: "test.unavailable.image-import")
        }
        let url = photo()
        XCTAssertNil(StoryCreationRendering.readPhoto(url, client: unavailable))
        XCTAssertNil(StoryCreationSourceLocation.photo(at: url, client: unavailable))
        XCTAssertEqual(connections, 0)
    }

    func testStoryImportRejectsMalformedFileAndAbsentGps() {
        let invalid = temporaryDirectory.appendingPathComponent("invalid.jpg")
        try! Data([1, 2, 3, 4]).write(to: invalid)
        let valid = photo()
        let done = expectation(description: "invalid import")
        DispatchQueue.global().async {
            XCTAssertNil(StoryCreationRendering.readPhoto(invalid, client: self.client))
            XCTAssertNil(StoryCreationSourceLocation.photo(at: invalid, client: self.client))
            XCTAssertNil(StoryCreationSourceLocation.photo(at: valid, client: self.client))
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }
}

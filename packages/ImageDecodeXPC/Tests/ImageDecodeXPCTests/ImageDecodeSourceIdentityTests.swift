import XCTest
import CoreGraphics
import ImageIO
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

final class ImageDecodeSourceIdentityTests: XCTestCase {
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

    private func png(red: CGFloat) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: red, green: 0.2, blue: 0.3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func options(_ identity: String?) -> ImageDecodeOptions {
        var options = ImageDecodeOptions(maxPixelSize: 40)
        options.sourceIdentity = identity
        return options
    }

    private func decode(_ data: Data, _ identity: String?) -> CGImage? {
        let completed = expectation(description: "decoded")
        var image: CGImage?
        client.decode(data, options: options(identity)) {
            image = $0?.image
            completed.fulfill()
        }
        wait(for: [completed], timeout: 10)
        return image
    }

    private func redComponent(_ image: CGImage?) throws -> UInt8 {
        let image = try XCTUnwrap(image)
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return context.data!.assumingMemoryBound(to: UInt8.self)[0]
    }

    func testDifferentIdentitiesNeverShareACachedImage() throws {
        let first = try png(red: 1)
        let second = try png(red: 0)
        XCTAssertEqual(first.count, second.count)
        let a = decode(first, "resource:a")
        let b = decode(second, "resource:b")
        XCTAssertNotNil(a)
        XCTAssertFalse(a === b)
        XCTAssertGreaterThan(try redComponent(a), 200)
        XCTAssertLessThan(try redComponent(b), 50)
    }

    func testSameIdentityReturnsTheCachedImage() throws {
        let data = try png(red: 1)
        let first = decode(data, "resource:same")
        let copy = Data(data)
        let second = decode(copy, "resource:same")
        XCTAssertNotNil(first)
        XCTAssertTrue(first === second)
    }

    func testIdentityAndAnonymousKeysStayApart() throws {
        let data = try png(red: 1)
        let anonymous = decode(data, nil)
        let identified = decode(data, "resource:c")
        XCTAssertNotNil(anonymous)
        XCTAssertFalse(anonymous === identified)
    }
}

import XCTest
import CoreGraphics
import ImageIO
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

final class RemoteImageSourceIdentityTests: XCTestCase {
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

    private let thumbnailOptions = [kCGImageSourceThumbnailMaxPixelSize as String: 40 as NSNumber] as CFDictionary

    private func offMain<T>(_ body: @escaping () -> T) -> T {
        let done = expectation(description: "background")
        var value: T?
        DispatchQueue.global().async {
            value = body()
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return value!
    }

    private func thumbnail(_ data: Data, _ identity: String?) -> CGImage? {
        let source = RemoteImageSource(data: data, sourceIdentity: identity, client: client)
        let options = thumbnailOptions
        return offMain { remoteImageSourceCreateThumbnailAtIndex(source, 0, options) }
    }

    private func redComponent(_ image: CGImage?) throws -> UInt8 {
        let image = try XCTUnwrap(image)
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return context.data!.assumingMemoryBound(to: UInt8.self)[0]
    }

    func testSourcesWithDifferentIdentitiesNeverShareAnImage() throws {
        let first = try png(red: 1)
        let second = try png(red: 0)
        XCTAssertEqual(first.count, second.count)
        let a = thumbnail(first, "cloud:a:\(first.count)")
        let b = thumbnail(second, "cloud:b:\(second.count)")
        XCTAssertFalse(a === b)
        XCTAssertGreaterThan(try redComponent(a), 200)
        XCTAssertLessThan(try redComponent(b), 50)
    }

    func testDrawHitsThePrefetchedImageForTheSameIdentity() throws {
        let data = try png(red: 1)
        var options = ImageDecodeOptions(maxPixelSize: 40, transform: false)
        options.sourceIdentity = "cloud:prefetch:\(data.count)"
        let prefetched = expectation(description: "prefetched")
        client.prefetchBatch([(data, options)]) { prefetched.fulfill() }
        wait(for: [prefetched], timeout: 10)
        let sent = ImageDecodeClient.sentCount
        let drawn = thumbnail(Data(data), "cloud:prefetch:\(data.count)")
        XCTAssertNotNil(drawn)
        XCTAssertEqual(ImageDecodeClient.sentCount, sent)
    }

    func testIdentifiedAndAnonymousSourcesStayApart() throws {
        let data = try png(red: 1)
        let identified = thumbnail(data, "cloud:c:\(data.count)")
        let anonymous = thumbnail(data, nil)
        XCTAssertNotNil(identified)
        XCTAssertFalse(identified === anonymous)
    }

    func testIncrementalSourcesDropTheIdentity() throws {
        let data = try png(red: 1)
        let identified = thumbnail(data, "cloud:d:\(data.count)")
        let incremental = RemoteImageSource(data: Data(), incremental: true, sourceIdentity: "cloud:d:\(data.count)", client: client)
        remoteImageSourceUpdateData(incremental, data as CFData, true)
        let options = thumbnailOptions
        let updated = offMain { remoteImageSourceCreateThumbnailAtIndex(incremental, 0, options) }
        XCTAssertNotNil(updated)
        XCTAssertFalse(identified === updated)
    }
}

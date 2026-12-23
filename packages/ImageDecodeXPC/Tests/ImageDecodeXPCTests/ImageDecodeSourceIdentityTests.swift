import XCTest
import CoreGraphics
import ImageIO
@testable import ImageDecodeXPC

final class ImageDecodeSourceIdentityTests: ImageDecodeLiveTestCase {
    private let thumbnailOptions = [kCGImageSourceThumbnailMaxPixelSize as String: 40 as NSNumber] as CFDictionary

    private func png(red: CGFloat) throws -> Data {
        try makeEncodedImage(width: 40, height: 40, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue, red: red, green: 0.2, blue: 0.3)
    }

    private func decode(_ data: Data, _ identity: String?) -> CGImage? {
        var options = ImageDecodeOptions(maxPixelSize: 40)
        options.sourceIdentity = identity
        return remote(data, options: options, timeout: 10)?.image
    }

    private func thumbnail(_ data: Data, _ identity: String?) -> CGImage? {
        let source = RemoteImageSource(data: data, sourceIdentity: identity, client: client)
        let options = thumbnailOptions
        return onBackground(timeout: 10) { remoteImageSourceCreateThumbnailAtIndex(source, 0, options) }
    }

    func testThumbnailOptionKeysMatchImageIO() {
        XCTAssertEqual(RemoteImageOption.maxPixelSize, kCGImageSourceThumbnailMaxPixelSize as String)
        XCTAssertEqual(RemoteImageOption.transform, kCGImageSourceCreateThumbnailWithTransform as String)
    }

    func testDifferentIdentitiesNeverShareACachedImage() throws {
        let first = try png(red: 1), second = try png(red: 0)
        XCTAssertEqual(first.count, second.count)
        let a = decode(first, "resource:a"), b = decode(second, "resource:b")
        XCTAssertNotNil(a)
        XCTAssertFalse(a === b)
        XCTAssertGreaterThan(try redComponent(a), 200)
        XCTAssertLessThan(try redComponent(b), 50)
    }

    func testSameIdentityReturnsTheCachedImage() throws {
        let data = try png(red: 1)
        let first = decode(data, "resource:same")
        let second = decode(Data(data), "resource:same")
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

    func testSourcesWithDifferentIdentitiesNeverShareAnImage() throws {
        let first = try png(red: 1), second = try png(red: 0)
        XCTAssertEqual(first.count, second.count)
        let a = thumbnail(first, "cloud:a:\(first.count)"), b = thumbnail(second, "cloud:b:\(second.count)")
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
        XCTAssertNotNil(thumbnail(Data(data), "cloud:prefetch:\(data.count)"))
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
        let updated = onBackground(timeout: 10) { remoteImageSourceCreateThumbnailAtIndex(incremental, 0, options) }
        XCTAssertNotNil(updated)
        XCTAssertFalse(identified === updated)
    }

    func testSourceIdentityCacheSkipsIdentityIndexAndServesDistinctMainThreadCopy() throws {
        var large = try png(red: 0.2)
        large.append(Data(repeating: 0, count: ImageDecodeLimits.maximumMainThreadLookupBytes + 4096))
        var options = ImageDecodeOptions(maxPixelSize: 32)
        options.sourceIdentity = "cloud:large:\(large.count)"
        XCTAssertNotNil(remote(large, options: options, timeout: 5)?.image)
        XCTAssertEqual(client.identityIndexCount, 0)
        var distinctCopy = Data(capacity: large.count)
        distinctCopy.append(large)
        XCTAssertNotNil(client.decodeSynchronously(distinctCopy, options: options)?.image)
    }
}

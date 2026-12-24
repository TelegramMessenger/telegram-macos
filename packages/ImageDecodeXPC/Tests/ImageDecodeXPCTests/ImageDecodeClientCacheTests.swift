import XCTest
@testable import ImageDecodeXPC

final class ImageDecodeClientCacheTests: XCTestCase {
    func testClientCacheScrollExpiryPurgeKeysAndBatchDeduplication() {
        let now = Locked<TimeInterval>(0)
        withFakeClient(.photoSized, cachesResults: true, cacheClock: { now.current }) { client, service in
            let photos = 48, options = ImageDecodeOptions(maxPixelSize: 640)
            for i in 0 ..< photos {
                let data = makePhotoPayload(i)
                let prefetched = expectation(description: "prefetch \(i)")
                client.prefetchBatch([(data, options)]) { prefetched.fulfill() }
                wait(for: [prefetched], timeout: 5)
                XCTAssertNotNil(onBackground(timeout: 5) { client.decodeSynchronously(data, options: options)?.image })
            }
            let afterDraw = client.cachedCost
            now.withLock { $0 = ImageDecodeClient.cacheHitLifetime }
            waitUntil(timeout: ImageDecodeClient.cacheHitLifetime + 1) { client.cachedCost == 0 }
            XCTAssertEqual(service.callCount, photos)
            XCTAssertGreaterThan(afterDraw, 32 * 1024 * 1024)
            XCTAssertEqual(client.cachedCost, 0)
        }

        withFakeClient(.photoSized, cachesResults: true) { client, service in
            let options = ImageDecodeOptions(maxPixelSize: 1280)
            let payloads = (0 ..< 24).map { makePhotoPayload($0) }
            let prefetched = expectation(description: "prefetch")
            client.prefetchBatch(payloads.map { ($0, options) }) { prefetched.fulfill() }
            wait(for: [prefetched], timeout: 10)
            XCTAssertGreaterThan(client.cachedCost, 32 * 1024 * 1024)
            client.purgeCache()
            XCTAssertEqual(client.cachedCost, 0); XCTAssertEqual(client.identityIndexCount, 0)
            let calls = service.callCount
            XCTAssertNotNil(onBackground(timeout: 5) { client.decodeSynchronously(payloads[0], options: options)?.image })
            XCTAssertEqual(service.callCount, calls + 1)
        }

        let data = Data(repeating: 0xAB, count: 128)
        let small = ImageDecodeOptions(maxPixelSize: 64), large = ImageDecodeOptions(maxPixelSize: 512)
        let frameZero = ImageDecodeOptions(maxPixelSize: 64, frameIndex: 0), frameOne = ImageDecodeOptions(maxPixelSize: 64, frameIndex: 1)
        XCTAssertNotEqual(ImageDecodeClient.CacheKey(data: data, options: small).hashValue, ImageDecodeClient.CacheKey(data: data, options: large).hashValue)
        XCTAssertNotEqual(ImageDecodeClient.CacheKey(data: data, options: frameZero).hashValue, ImageDecodeClient.CacheKey(data: data, options: frameOne).hashValue)
        XCTAssertNotEqual(ImageDecodeClient.IdentityKey(data: data, options: small).hashValue, ImageDecodeClient.IdentityKey(data: data, options: large).hashValue)
        XCTAssertNotEqual(ImageDecodeClient.IdentityKey(data: data, options: frameZero).hashValue, ImageDecodeClient.IdentityKey(data: data, options: frameOne).hashValue)
        XCTAssertNotEqual(ImageDecodeClient.CacheKey(data: data, options: small, formatsRestricted: false), ImageDecodeClient.CacheKey(data: data, options: small, formatsRestricted: true))

        withFakeClient(.photoSized, cachesResults: true) { client, _ in
            let dataA = Data([1, 2, 3]), dataB = Data([4, 5, 6]), opt = ImageDecodeOptions(maxPixelSize: 64)
            let primed = expectation(description: "prime")
            client.decode(dataA, options: opt) { XCTAssertNotNil($0?.image); primed.fulfill() }
            wait(for: [primed], timeout: 5)
            let sentBeforeBatch = ImageDecodeClient.sentCount
            let batchDone = expectation(description: "batch cached")
            client.decodeBatch([(dataA, opt), (dataA, opt)]) { XCTAssertEqual($0.count, 2); XCTAssertNotNil($0[0]?.image); XCTAssertNotNil($0[1]?.image); batchDone.fulfill() }
            wait(for: [batchDone], timeout: 5)
            XCTAssertEqual(ImageDecodeClient.sentCount, sentBeforeBatch)
            let sentBeforePrefetch = ImageDecodeClient.sentCount
            let prefetched = expectation(description: "prefetch mixed")
            let task = client.cancellablePrefetchBatch([(dataA, opt), (dataB, opt)]) { prefetched.fulfill() }
            wait(for: [prefetched], timeout: 5)
            withExtendedLifetime(task) {}
            XCTAssertEqual(ImageDecodeClient.sentCount - sentBeforePrefetch, 1)
        }
    }
}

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

    func testLargePicturesThatDifferOnlyOutsideTheSampledPartsKeepTheirOwnResults() {
        let position = 4200, service = FakeImageDecodeService()
        service.onDecode = { _, request, answer in
            var reply = ImageDecodeReply(width: 1, height: 1)
            reply.properties = ["input": Int(request.source[request.source.startIndex + position])]
            reply.pixels = Data([0, 0, 0, 255])
            (reply.pixelWidth, reply.pixelHeight, reply.rowBytes) = (1, 1, 4)
            answer(.message(reply.message))
        }
        let first = makePhotoPayload(7, count: 400_000)
        var second = first
        second[position] = 8
        XCTAssertGreaterThan(first.count, ImageDecodeLimits.maximumMainThreadLookupBytes)
        XCTAssertEqual(ImageDecodeClient.IdentityKey.digest(first), ImageDecodeClient.IdentityKey.digest(second))
        withFakeClient(service, cachesResults: true, cacheClock: { 0 }) { client, service in
            func input(_ data: Data) -> Int? { client.decodeSynchronously(data)?.properties["input"] as? Int }
            XCTAssertNil(input(first))
            XCTAssertEqual(onBackground { input(first) }, 7)
            XCTAssertEqual(input(first), 7); XCTAssertNil(input(second))
            XCTAssertEqual(onBackground { input(second) }, 8)
            XCTAssertEqual(input(second), 8); XCTAssertNotEqual(input(first), 8)
            XCTAssertEqual(onBackground { input(first) }, 7)
            XCTAssertEqual(input(first), 7); XCTAssertNotEqual(input(second), 7)
            for copy in [Data([UInt8](first)), (Data([1]) + first).dropFirst()] { XCTAssertEqual(onBackground { input(copy) }, 7) }
            XCTAssertEqual(onBackground { input(second) }, 8)
            XCTAssertEqual(service.callCount, 2)
        }
    }

    func testKeysReadEveryByteOfThePictureAndIgnoreWhereItLies() {
        for count in [1, 7, 8, 9, 65_535, 65_536, 65_537, 131_085] {
            let data = Data((0 ..< count).map { UInt8(truncatingIfNeeded: $0 &* 31) }), key = ImageDecodeSessionState.key(data)
            XCTAssertEqual(ImageDecodeSessionState.key((Data([1, 2, 3]) + data).dropFirst(3)), key)
            for position in Set([0, 7, 8, 65_535, 65_536, count - 1]) where position < count {
                var changed = data
                changed[position] ^= 1
                XCTAssertNotEqual(ImageDecodeSessionState.key(changed), key)
            }
        }
        let photo = makePhotoPayload(3, count: 300_000), digest = ImageDecodeClient.IdentityKey.digest(photo)
        XCTAssertEqual(ImageDecodeClient.IdentityKey.digest((Data([1, 2, 3]) + photo).dropFirst(3)), digest)
        for position in [0, 4_095, 4_096, 4_159, 295_840, 295_904, 299_999] {
            var changed = photo
            changed[position] ^= 1
            XCTAssertNotEqual(ImageDecodeClient.IdentityKey.digest(changed), digest)
        }
    }

    func testFramesOfOneFileAreHashedOnceWhenTheCallerKeepsTheKey() {
        withFakeClient { client, service in
            let hashes = Locked(0), data = Data(repeating: 9, count: 1024 * 1024)
            client.payloadKeyForData = { hashes.withLock { $0 += 1 }; return ImageDecodeSessionState.key($0) }
            onBackground {
                let film = client.uncached()
                var key: UInt64?
                for index in 0 ..< 5 {
                    XCTAssertNotNil(film.decodeSynchronouslyWithStatus(data, options: ImageDecodeOptions(frameIndex: index), payloadKey: &key).result)
                }
                XCTAssertEqual(key, ImageDecodeSessionState.key(data))
            }
            XCTAssertEqual(hashes.current, 1); XCTAssertEqual(service.callCount, 5)
        }
    }

    func testACrashRefusesOnlyTheFileThatCausedItWhenTheCallerKeepsTheKey() {
        let service = FakeImageDecodeService(), bad = makePhotoPayload(7, count: 400_000)
        var good = bad
        good[4200] = 8
        service.onDecode = { _, request, answer in
            answer(request.options.frameIndex == 1 && request.source == bad ? .blamedCrash : FakeImageDecodeService.onePixelReply(request, count: 3))
        }
        withFakeClient(service, cachesResults: true, cacheClock: { 0 }) { [good] client, service in
            onBackground {
                let film = client.uncached()
                var badKey: UInt64?, goodKey: UInt64?
                func frame(_ data: Data, _ index: Int, _ key: inout UInt64?) -> ImageDecodeOutcome {
                    film.decodeSynchronouslyWithStatus(data, options: ImageDecodeOptions(frameIndex: index), payloadKey: &key)
                }
                XCTAssertNotNil(client.decodeSynchronously(bad)); XCTAssertNotNil(client.decodeSynchronously(good))
                XCTAssertNotNil(frame(bad, 0, &badKey).result); XCTAssertNotNil(frame(good, 0, &goodKey).result)
                for index in [1, 0] {
                    guard case .terminalFailure = frame(bad, index, &badKey) else { return XCTFail("must be terminal") }
                }
                XCTAssertTrue(client.isPayloadPoisoned(bad)); XCTAssertFalse(client.isPayloadPoisoned(good))
                XCTAssertNil(client.decodeSynchronously(bad)); XCTAssertNotNil(client.decodeSynchronously(good))
                XCTAssertNotNil(frame(good, 1, &goodKey).result)
                XCTAssertEqual(service.callCount, 6)
            }
        }
    }
}

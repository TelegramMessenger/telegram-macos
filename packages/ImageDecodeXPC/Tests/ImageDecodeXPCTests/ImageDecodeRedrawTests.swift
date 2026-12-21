import XCTest
@testable import ImageDecodeXPC

final class ImageDecodeRedrawTests: XCTestCase {
    private var service: FakeImageDecodeService!
    private var listener: NSXPCListener!

    override func setUp() {
        super.setUp()
        service = .photoSized
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        ImageDecodeRedraw.releasesDrawn = true
    }

    override func tearDown() {
        service.close()
        listener.invalidate()
        ImageDecodeRedraw.releasesDrawn = true
        super.tearDown()
    }

    private func makeClient() -> ImageDecodeClient {
        let endpoint = listener.endpoint
        let client = ImageDecodeClient(cachesResults: true) { NSXPCConnection(listenerEndpoint: endpoint) }
        client.makeBoard = { nil }
        return client
    }

    private func prefetch(_ client: ImageDecodeClient, _ values: [(Data, ImageDecodeOptions)]) {
        let done = expectation(description: "prefetch")
        client.prefetchBatch(values) { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    private func settle() { RunLoop.current.run(until: Date().addingTimeInterval(0.3)) }

    func testDrawsReleasePrefetchedAndColdDecodesButPreserveOutsideAndCancelledHits() {
        let client = makeClient()
        let full = (makePhotoPayload(1), ImageDecodeOptions(maxPixelSize: 640))
        let thumb = (makePhotoPayload(2, count: 2_000), ImageDecodeOptions(maxPixelSize: 150, transform: false))
        prefetch(client, [full, thumb])
        XCTAssertGreaterThan(client.cachedCost, 640 * 480 * 4)
        XCTAssertEqual(onBackground(timeout: 10) {
            ImageDecodeRedraw.perform { () -> Bool? in
                guard client.decodeSynchronously(full.0, options: full.1)?.image != nil,
                      client.decodeSynchronously(thumb.0, options: thumb.1)?.image != nil else { return nil }
                return true
            }
        }, true)
        waitUntil { client.cachedCost == 0 }
        XCTAssertEqual(client.cachedCost, 0)
        XCTAssertEqual(service.callCount, 2)

        let cold = (makePhotoPayload(3), ImageDecodeOptions(maxPixelSize: 512))
        XCTAssertNotNil(onBackground(timeout: 10) { ImageDecodeRedraw.perform { client.decodeSynchronously(cold.0, options: cold.1)?.image } })
        waitUntil { client.cachedCost == 0 }
        XCTAssertEqual(client.cachedCost, 0)
        XCTAssertEqual(service.callCount, 3)

        let outside = (makePhotoPayload(4), ImageDecodeOptions(maxPixelSize: 512))
        prefetch(client, [outside])
        XCTAssertNotNil(onBackground(timeout: 10) { client.decodeSynchronously(outside.0, options: outside.1)?.image })
        settle()
        XCTAssertGreaterThan(client.cachedCost, 0)
        XCTAssertNotNil(client.decodeSynchronously(outside.0, options: outside.1)?.image)
        XCTAssertEqual(service.callCount, 4)

        let cancelled = (makePhotoPayload(5), ImageDecodeOptions(maxPixelSize: 512))
        client.purgeCache()
        prefetch(client, [cancelled])
        XCTAssertNil(onBackground(timeout: 10) { ImageDecodeRedraw.perform { () -> Bool? in _ = client.decodeSynchronously(cancelled.0, options: cancelled.1); return nil } })
        settle()
        XCTAssertGreaterThan(client.cachedCost, 0)
    }

    func testMainThreadLookupMissKeepsPrefetchAndFullHitReleasesImmediately() {
        let client = makeClient()
        let cached = (makePhotoPayload(6, count: 4_000), ImageDecodeOptions(maxPixelSize: 300))
        let missing = (makePhotoPayload(7, count: 4_000), ImageDecodeOptions(maxPixelSize: 300))
        prefetch(client, [cached])
        let cost = client.cachedCost
        let missedAttempt = ImageDecodeCacheLookup.perform {
            ImageDecodeRedraw.perform { () -> Bool? in
                let a = client.decodeSynchronously(cached.0, options: cached.1)?.image
                let b = client.decodeSynchronously(missing.0, options: missing.1)?.image
                return a != nil || b != nil ? true : nil
            }
        }
        XCTAssertTrue(missedAttempt.missed)
        settle()
        XCTAssertEqual(client.cachedCost, cost)
        XCTAssertEqual(onBackground(timeout: 10) {
            ImageDecodeRedraw.perform { () -> Bool? in
                guard client.decodeSynchronously(cached.0, options: cached.1)?.image != nil,
                      client.decodeSynchronously(missing.0, options: missing.1)?.image != nil else { return nil }
                return true
            }
        }, true)
        waitUntil { client.cachedCost == 0 }
        XCTAssertEqual(client.cachedCost, 0)
        XCTAssertEqual(service.callCount, 2)

        let hit = (makePhotoPayload(8, count: 4_000), ImageDecodeOptions(maxPixelSize: 300))
        prefetch(client, [hit])
        let hitAttempt = ImageDecodeCacheLookup.perform { ImageDecodeRedraw.perform { client.decodeSynchronously(hit.0, options: hit.1)?.image } }
        XCTAssertFalse(hitAttempt.missed)
        XCTAssertNotNil(hitAttempt.value)
        waitUntil { client.cachedCost == 0 }
        XCTAssertEqual(client.cachedCost, 0)
    }

    func testStaleReleaseNestedDrawsRepeatedMainPaintsAndDisableToggle() throws {
        let client = makeClient()
        let full = (makePhotoPayload(9), ImageDecodeOptions(maxPixelSize: 512))
        prefetch(client, [full])
        let old = try XCTUnwrap(client.decodeSynchronously(full.0, options: full.1)?.image)
        let stale = ImageDecodeRedraw.Drawn(client: client, data: full.0, options: full.1, image: old)
        client.purgeCache()
        prefetch(client, [full])
        let cost = client.cachedCost
        XCTAssertGreaterThan(cost, 0)
        XCTAssertFalse(client.releaseDrawn(stale))
        XCTAssertEqual(client.cachedCost, cost)
        let another = (makePhotoPayload(14), ImageDecodeOptions(maxPixelSize: 128))
        prefetch(client, [another])
        XCTAssertNotNil(ImageDecodeRedraw.perform {
            ImageDecodeRedraw.record(client, data: full.0, options: full.1, image: old)
            return client.decodeSynchronously(another.0, options: another.1)?.image
        })
        waitUntil { client.cachedCost == cost }
        XCTAssertEqual(client.cachedCost, cost)
        XCTAssertNotNil(client.decodeSynchronously(full.0, options: full.1)?.image)

        let nested = (makePhotoPayload(10), ImageDecodeOptions(maxPixelSize: 512))
        client.purgeCache()
        prefetch(client, [nested])
        let nestedCost = client.cachedCost
        let duringOuter = onBackground(timeout: 10) { () -> Int? in
            ImageDecodeRedraw.perform { () -> Int? in
                _ = ImageDecodeRedraw.perform { client.decodeSynchronously(nested.0, options: nested.1)?.image }
                Thread.sleep(forTimeInterval: 0.2)
                return client.cachedCost
            }
        }
        XCTAssertEqual(duringOuter, nestedCost)
        waitUntil { client.cachedCost == 0 }
        XCTAssertEqual(client.cachedCost, 0)

        let images = [makePhotoPayload(12, count: 4_000), makePhotoPayload(13, count: 4_000)]
        let options = ImageDecodeOptions(maxPixelSize: 300)
        let callsBefore = service.callCount
        prefetch(client, images.map { ($0, options) })
        let cached = try images.map { try XCTUnwrap(client.decodeSynchronously($0, options: options)?.image) }
        let releases = ImageDecodeRedraw.releasedCount
        for _ in 0 ..< 60 {
            let pass = ImageDecodeCacheLookup.perform {
                ImageDecodeRedraw.perform {
                    for row in 0 ..< 60 {
                        let i = row % images.count
                        XCTAssertTrue(ImageDecodeRedraw.perform { client.decodeSynchronously(images[i], options: options)?.image } === cached[i])
                    }
                    return true
                }
            }
            XCTAssertFalse(pass.missed)
        }
        XCTAssertEqual(service.callCount - callsBefore, images.count)
        waitUntil { ImageDecodeRedraw.releasedCount >= releases + images.count }
        XCTAssertEqual(client.cachedCost, 0)
        XCTAssertEqual(ImageDecodeRedraw.releasedCount - releases, images.count)

        let kept = (makePhotoPayload(11), ImageDecodeOptions(maxPixelSize: 512))
        prefetch(client, [kept])
        ImageDecodeRedraw.releasesDrawn = false
        XCTAssertNotNil(onBackground(timeout: 10) { ImageDecodeRedraw.perform { client.decodeSynchronously(kept.0, options: kept.1)?.image } })
        settle()
        XCTAssertGreaterThan(client.cachedCost, 0)
    }
}

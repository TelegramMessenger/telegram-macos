import XCTest
import IOSurface
@testable import ImageDecodeXPC

private final class CountingService: NSObject, NSXPCListenerDelegate, ImageDecodeServiceXPC {
    private let lock = NSLock()
    private var connections: [NSXPCConnection] = []
    private var calls = 0

    var callCount: Int { lock.lock(); defer { lock.unlock() }; return calls }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = ImageDecodeLimits.interface()
        connection.exportedObject = ImageDecodeServiceTransport(self)
        lock.lock()
        connections.append(connection)
        lock.unlock()
        connection.resume()
        return true
    }

    func close() {
        lock.lock()
        let connections = connections
        lock.unlock()
        connections.forEach { $0.invalidate() }
    }

    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func setVisibleConsumer(_ visible: Bool) {}
    func memory(reply: @escaping (UInt64) -> Void) { reply(0) }
    func loadedFrameworks(reply: @escaping ([String], [String]) -> Void) { reply([], []) }
    func attachBoard(_ board: IOSurface) {}

    func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) {
        lock.lock()
        calls += 1
        lock.unlock()
        let width = max(1, (options["maximum"] as? NSNumber)?.intValue ?? 1)
        let height = max(1, width * 3 / 4)
        let pixels = Data(count: width * height * 4)
        let metadata: [String: Any] = ["width": width, "height": height, "count": 1, "orientation": 1, "pixelWidth": width, "pixelHeight": height, "rowBytes": width * 4, "properties": [:] as [String: Any]]
        reply(nil, pixels, metadata as NSDictionary)
    }
}

final class ImageDecodeRedrawTests: XCTestCase {
    private var service: CountingService!
    private var listener: NSXPCListener!

    override func setUp() {
        super.setUp()
        service = CountingService()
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

    private func photo(_ seed: Int, count: Int = 120_000) -> Data {
        var data = Data(repeating: UInt8(truncatingIfNeeded: seed), count: count)
        data[0] = UInt8(truncatingIfNeeded: seed)
        data[1] = UInt8(truncatingIfNeeded: seed >> 8)
        return data
    }

    private func prefetch(_ client: ImageDecodeClient, _ values: [(Data, ImageDecodeOptions)]) {
        let done = expectation(description: "prefetch")
        client.prefetchBatch(values) { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    private func onBackground<T>(_ body: @escaping () -> T) -> T {
        var value: T?
        let done = expectation(description: "background")
        DispatchQueue.global().async {
            value = body()
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return value!
    }

    private func waitForCost(_ client: ImageDecodeClient, _ expected: Int, timeout: TimeInterval = 2) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, client.cachedCost != expected {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    }

    func testADrawReleasesThePrefetchedDecodesItRedrew() {
        let client = makeClient()
        let full = (photo(1), ImageDecodeOptions(maxPixelSize: 640))
        let thumbnail = (photo(2, count: 2_000), ImageDecodeOptions(maxPixelSize: 150, transform: false))
        prefetch(client, [full, thumbnail])
        XCTAssertGreaterThan(client.cachedCost, 640 * 480 * 4)
        let drawn = onBackground {
            ImageDecodeRedraw.perform { () -> Bool? in
                guard client.decodeSynchronously(full.0, options: full.1)?.image != nil,
                      client.decodeSynchronously(thumbnail.0, options: thumbnail.1)?.image != nil else { return nil }
                return true
            }
        }
        XCTAssertEqual(drawn, true)
        waitForCost(client, 0)
        XCTAssertEqual(client.cachedCost, 0, "a decode the caller redrew stayed in the client cache")
        XCTAssertEqual(service.callCount, 2, "the draw decoded again instead of using its prefetch")
    }

    func testADrawWithoutAPrefetchReleasesTheDecodeItMade() {
        let client = makeClient()
        let full = (photo(3), ImageDecodeOptions(maxPixelSize: 512))
        let drawn = onBackground {
            ImageDecodeRedraw.perform { client.decodeSynchronously(full.0, options: full.1)?.image }
        }
        XCTAssertNotNil(drawn)
        waitForCost(client, 0)
        XCTAssertEqual(client.cachedCost, 0)
        XCTAssertEqual(service.callCount, 1)
    }

    func testHitsOutsideADrawKeepTheirLifetime() {
        let client = makeClient()
        let full = (photo(4), ImageDecodeOptions(maxPixelSize: 512))
        prefetch(client, [full])
        XCTAssertNotNil(onBackground { client.decodeSynchronously(full.0, options: full.1)?.image })
        settle()
        XCTAssertGreaterThan(client.cachedCost, 0)
        XCTAssertNotNil(client.decodeSynchronously(full.0, options: full.1)?.image, "the same image shown again right away decoded again")
        XCTAssertEqual(service.callCount, 1)
    }

    func testAFailedOrCancelledDrawKeepsItsDecodes() {
        let client = makeClient()
        let full = (photo(5), ImageDecodeOptions(maxPixelSize: 512))
        prefetch(client, [full])
        let drawn = onBackground {
            ImageDecodeRedraw.perform { () -> Bool? in
                _ = client.decodeSynchronously(full.0, options: full.1)
                return nil
            }
        }
        XCTAssertNil(drawn)
        settle()
        XCTAssertGreaterThan(client.cachedCost, 0, "a cancelled draw dropped the decode its next draw needs")
    }

    func testAMainThreadAttemptThatMissedKeepsWhatItHitForTheRetry() {
        let client = makeClient()
        let cached = (photo(6, count: 4_000), ImageDecodeOptions(maxPixelSize: 300))
        let missing = (photo(7, count: 4_000), ImageDecodeOptions(maxPixelSize: 300))
        prefetch(client, [cached])
        let cost = client.cachedCost
        let attempt = ImageDecodeCacheLookup.perform {
            ImageDecodeRedraw.perform { () -> Bool? in
                let first = client.decodeSynchronously(cached.0, options: cached.1)?.image
                let second = client.decodeSynchronously(missing.0, options: missing.1)?.image
                return first != nil || second != nil ? true : nil
            }
        }
        XCTAssertTrue(attempt.missed)
        settle()
        XCTAssertEqual(client.cachedCost, cost, "the thread-pool retry of a missed main-thread draw lost its prefetch")
        let retried = onBackground {
            ImageDecodeRedraw.perform { () -> Bool? in
                guard client.decodeSynchronously(cached.0, options: cached.1)?.image != nil,
                      client.decodeSynchronously(missing.0, options: missing.1)?.image != nil else { return nil }
                return true
            }
        }
        XCTAssertEqual(retried, true)
        waitForCost(client, 0)
        XCTAssertEqual(client.cachedCost, 0)
        XCTAssertEqual(service.callCount, 2)
    }

    func testAMainThreadAttemptThatHitEverythingReleasesAtOnce() {
        let client = makeClient()
        let cached = (photo(8, count: 4_000), ImageDecodeOptions(maxPixelSize: 300))
        prefetch(client, [cached])
        let attempt = ImageDecodeCacheLookup.perform {
            ImageDecodeRedraw.perform { client.decodeSynchronously(cached.0, options: cached.1)?.image }
        }
        XCTAssertFalse(attempt.missed)
        XCTAssertNotNil(attempt.value)
        waitForCost(client, 0)
        XCTAssertEqual(client.cachedCost, 0)
    }

    func testAReleaseNeverDropsANewerDecodeOfTheSameImage() {
        let client = makeClient()
        let full = (photo(9), ImageDecodeOptions(maxPixelSize: 512))
        prefetch(client, [full])
        guard let old = client.decodeSynchronously(full.0, options: full.1)?.image else { return XCTFail() }
        let stale = ImageDecodeRedraw.Drawn(client: client, data: full.0, options: full.1, image: old)
        client.purgeCache()
        prefetch(client, [full])
        let cost = client.cachedCost
        XCTAssertGreaterThan(cost, 0)
        XCTAssertFalse(client.releaseDrawn(stale))
        XCTAssertEqual(client.cachedCost, cost)
    }

    func testNestedDrawsReleaseOnlyWhenTheOuterDrawEnds() {
        let client = makeClient()
        let full = (photo(10), ImageDecodeOptions(maxPixelSize: 512))
        prefetch(client, [full])
        let cost = client.cachedCost
        let outer = onBackground { () -> Int? in
            ImageDecodeRedraw.perform { () -> Int? in
                _ = ImageDecodeRedraw.perform { client.decodeSynchronously(full.0, options: full.1)?.image }
                Thread.sleep(forTimeInterval: 0.2)
                return client.cachedCost
            }
        }
        XCTAssertEqual(outer, cost, "an inner draw released a decode while the outer draw was still running")
        waitForCost(client, 0)
        XCTAssertEqual(client.cachedCost, 0)
    }

    func testTurningReleaseOffKeepsTheOldLifetime() {
        let client = makeClient()
        let full = (photo(11), ImageDecodeOptions(maxPixelSize: 512))
        prefetch(client, [full])
        ImageDecodeRedraw.releasesDrawn = false
        XCTAssertNotNil(onBackground { ImageDecodeRedraw.perform { client.decodeSynchronously(full.0, options: full.1)?.image } })
        settle()
        XCTAssertGreaterThan(client.cachedCost, 0)
    }
}

import XCTest
import IOSurface
@testable import ImageDecodeXPC

private final class PhotoSizedService: NSObject, NSXPCListenerDelegate, ImageDecodeServiceXPC {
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

private func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

final class ImageDecodeCacheHitLifetimeTests: XCTestCase {
    private final class Value {}

    func testAHitShortensTheEntryToTheHitLifetime() {
        var now: TimeInterval = 0
        let cache = ImageDecodeCache<Int, Value>(maximumCost: 100, maximumCount: 10, maximumAge: 120, hitLifetime: 5, clock: { now })
        weak var read: Value?
        weak var unread: Value?
        do {
            let first = Value(), second = Value()
            read = first
            unread = second
            cache.insert(first, forKey: 1, cost: 10)
            cache.insert(second, forKey: 2, cost: 10)
        }
        now = 1
        XCTAssertNotNil(cache.value(forKey: 1))
        now = 5.9
        XCTAssertNotNil(cache.value(forKey: 1))
        now = 10.8
        XCTAssertNotNil(cache.value(forKey: 1), "a hit within the lifetime keeps the entry")
        now = 15.9
        cache.removeExpired()
        XCTAssertNil(read, "an entry read once and then left alone outlived its hit lifetime")
        XCTAssertNotNil(unread, "an entry that was never read lost its full age")
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.totalCost, 10)
        now = 120
        cache.removeExpired()
        XCTAssertNil(unread)
        XCTAssertEqual(cache.totalCost, 0)
    }

    func testHitsNeverExtendAnEntryPastItsMaximumAge() {
        var now: TimeInterval = 0
        let cache = ImageDecodeCache<Int, Value>(maximumCost: 100, maximumCount: 10, maximumAge: 8, hitLifetime: 5, clock: { now })
        cache.insert(Value(), forKey: 1, cost: 10)
        for step in 1 ... 7 {
            now = TimeInterval(step)
            XCTAssertNotNil(cache.value(forKey: 1))
        }
        now = 8
        XCTAssertNil(cache.value(forKey: 1))
        XCTAssertEqual(cache.totalCost, 0)
    }

    func testWithoutAHitLifetimeReadsKeepTheFullAge() {
        var now: TimeInterval = 0
        let cache = ImageDecodeCache<Int, Value>(maximumCost: 100, maximumCount: 10, maximumAge: 120, clock: { now })
        cache.insert(Value(), forKey: 1, cost: 10)
        now = 1
        XCTAssertNotNil(cache.value(forKey: 1))
        now = 100
        cache.removeExpired()
        XCTAssertNotNil(cache.value(forKey: 1))
    }

    func testTheExpiryTimerReleasesAReadEntryWithoutAnotherAccess() {
        let released = expectation(description: "read entry released by the timer")
        final class Tracked { let onDeinit: () -> Void; init(_ f: @escaping () -> Void) { onDeinit = f }; deinit { onDeinit() } }
        let cache = ImageDecodeCache<Int, Tracked>(maximumCost: 100, maximumCount: 10, maximumAge: 120, hitLifetime: 0.05)
        cache.insert(Tracked { released.fulfill() }, forKey: 1, cost: 10)
        XCTAssertNotNil(cache.value(forKey: 1))
        wait(for: [released], timeout: 2)
        XCTAssertEqual(cache.count, 0)
    }

    func testChatScrollDrawsReleaseTheirIntermediateDecodesSoonAfterDrawing() {
        let service = PhotoSizedService()
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        defer { service.close(); listener.invalidate() }
        let photos = 48
        let bubblePixels = 640
        let measure: (ImageDecodeClient) -> (afterDraw: Int, later: Int, drawSeconds: Double, footprintDelta: Double) = { client in
            client.makeBoard = { nil }
            let base = footprintMB()
            let start = CFAbsoluteTimeGetCurrent()
            for index in 0 ..< photos {
                var data = Data(repeating: UInt8(truncatingIfNeeded: index), count: 120_000)
                data[0] = UInt8(truncatingIfNeeded: index)
                data[1] = UInt8(truncatingIfNeeded: index >> 8)
                let options = ImageDecodeOptions(maxPixelSize: bubblePixels)
                let prefetched = self.expectation(description: "prefetch \(index)")
                client.prefetchBatch([(data, options)]) { prefetched.fulfill() }
                self.wait(for: [prefetched], timeout: 5)
                let drawn = self.expectation(description: "draw \(index)")
                DispatchQueue.global().async {
                    XCTAssertNotNil(client.decodeSynchronously(data, options: options)?.image)
                    drawn.fulfill()
                }
                self.wait(for: [drawn], timeout: 5)
            }
            let drawSeconds = CFAbsoluteTimeGetCurrent() - start
            let afterDraw = client.cachedCost
            let deadline = Date().addingTimeInterval(ImageDecodeClient.cacheHitLifetime + 1)
            while Date() < deadline, client.cachedCost > 0 {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            return (afterDraw, client.cachedCost, drawSeconds, footprintMB() - base)
        }
        let client = ImageDecodeClient(cachesResults: true) { NSXPCConnection(listenerEndpoint: endpoint) }
        let result = measure(client)
        print(String(format: "ImageDecodeCacheHitLifetime: %d photos at %d px, held after drawing %.1f MB, %.0f s later %.1f MB, footprint delta %.1f MB, prefetch+draw %.0f ms, service calls %d", photos, bubblePixels, Double(result.afterDraw) / 1_048_576, ImageDecodeClient.cacheHitLifetime + 1, Double(result.later) / 1_048_576, result.footprintDelta, result.drawSeconds * 1000, service.callCount))
        XCTAssertEqual(service.callCount, photos, "a draw missed the decode its prefetch had just made")
        XCTAssertGreaterThan(result.afterDraw, 32 * 1024 * 1024)
        XCTAssertEqual(result.later, 0, "drawn decodes stayed in the client cache")
    }
}

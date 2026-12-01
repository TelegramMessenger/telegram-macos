import XCTest
import IOSurface
@testable import ImageDecodeXPC

private final class PurgeTestService: NSObject, NSXPCListenerDelegate, ImageDecodeServiceXPC {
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

private func purgeTestFootprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

final class ImageDecodeCachePurgeTests: XCTestCase {
    private final class Tracked {
        let onDeinit: () -> Void
        init(_ onDeinit: @escaping () -> Void = {}) { self.onDeinit = onDeinit }
        deinit { onDeinit() }
    }

    func testRemoveAllReleasesEveryValueAndReportsEveryKey() {
        var removed: [Int] = []
        let cache = ImageDecodeCache<Int, Tracked>(maximumCost: 100, maximumCount: 10, maximumAge: 120, onRemove: { removed.append($0) })
        var released = 0
        for key in 0 ..< 5 {
            cache.insert(Tracked { released += 1 }, forKey: key, cost: 10)
        }
        XCTAssertNotNil(cache.value(forKey: 2))
        cache.removeAll()
        XCTAssertEqual(released, 5)
        XCTAssertEqual(Set(removed), Set(0 ..< 5))
        XCTAssertEqual(removed.count, 5)
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(cache.totalCost, 0)
        XCTAssertNil(cache.value(forKey: 2))
        XCTAssertTrue(cache.insert(Tracked(), forKey: 7, cost: 100))
        XCTAssertEqual(cache.totalCost, 100)
        cache.removeAll()
        cache.removeAll()
        XCTAssertEqual(cache.count, 0)
    }

    func testPressurePurgeEmptiesTheClientCacheAndTheNextDrawDecodesAgain() {
        let service = PurgeTestService()
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        defer { service.close(); listener.invalidate() }

        let client = ImageDecodeClient(cachesResults: true) { NSXPCConnection(listenerEndpoint: endpoint) }
        client.makeBoard = { nil }
        let photos = 24
        let options = ImageDecodeOptions(maxPixelSize: 1280)
        var payloads: [Data] = []
        for index in 0 ..< photos {
            var data = Data(repeating: UInt8(truncatingIfNeeded: index), count: 120_000)
            data[0] = UInt8(truncatingIfNeeded: index)
            data[1] = UInt8(truncatingIfNeeded: index >> 8)
            payloads.append(data)
        }
        let base = purgeTestFootprintMB()
        let prefetched = expectation(description: "prefetch")
        client.prefetchBatch(payloads.map { ($0, options) }) { prefetched.fulfill() }
        wait(for: [prefetched], timeout: 10)
        let held = client.cachedCost
        let filledFootprint = purgeTestFootprintMB()
        XCTAssertGreaterThan(held, 32 * 1024 * 1024)

        let start = CFAbsoluteTimeGetCurrent()
        client.purgeCache()
        let purgeMilliseconds = (CFAbsoluteTimeGetCurrent() - start) * 1000
        let purgedFootprint = purgeTestFootprintMB()
        XCTAssertEqual(client.cachedCost, 0)
        XCTAssertEqual(client.identityIndexCount, 0)

        let calls = service.callCount
        let drawn = expectation(description: "draw after purge")
        DispatchQueue.global().async {
            XCTAssertNotNil(client.decodeSynchronously(payloads[0], options: options)?.image)
            drawn.fulfill()
        }
        wait(for: [drawn], timeout: 5)
        XCTAssertEqual(service.callCount, calls + 1, "a purged entry was still served from the cache")
        print(String(format: "ImageDecodeCachePurge: held %.1f MB in %d entries, footprint +%.1f MB, after purge +%.1f MB, purge %.2f ms", Double(held) / 1_048_576, photos, filledFootprint - base, purgedFootprint - base, purgeMilliseconds))
    }
}

import XCTest
@testable import ImageDecodeXPC

final class ImageDecodeCacheTests: XCTestCase {
    private struct ComparisonKey: Hashable {
        let id: Int
        var compare: (() -> Void)?
        static func == (lhs: Self, rhs: Self) -> Bool { guard lhs.id == rhs.id else { return false }; (lhs.compare ?? rhs.compare)?(); return true }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    private final class Value {
        let onDeinit: () -> Void
        init(_ onDeinit: @escaping () -> Void = {}) { self.onDeinit = onDeinit }
        deinit { onDeinit() }
    }

    func testEvictionCountBoundReplacementExpiryDeinitAndRemovals() {
        let lru = ImageDecodeCache<String, Int>(maximumCost: 10, maximumCount: 10, maximumAge: 120)
        XCTAssertTrue(lru.insert(1, forKey: "a", cost: 4))
        XCTAssertTrue(lru.insert(2, forKey: "b", cost: 4))
        XCTAssertEqual(lru.value(forKey: "a"), 1)
        XCTAssertTrue(lru.insert(3, forKey: "c", cost: 6))
        XCTAssertNil(lru.value(forKey: "b"))
        XCTAssertEqual(lru.value(forKey: "a"), 1)
        XCTAssertEqual(lru.value(forKey: "c"), 3)
        XCTAssertFalse(lru.insert(4, forKey: "tooLarge", cost: 11))
        XCTAssertFalse(lru.insert(5, forKey: "negative", cost: -1))
        XCTAssertEqual(lru.totalCost, 10); XCTAssertEqual(lru.count, 2)

        let zeroCost = ImageDecodeCache<Int, Int>(maximumCost: 10, maximumCount: 2, maximumAge: 120)
        for v in 0 ..< 100 { XCTAssertTrue(zeroCost.insert(v, forKey: v, cost: 0)); XCTAssertLessThanOrEqual(zeroCost.count, 2); XCTAssertEqual(zeroCost.totalCost, 0) }
        XCTAssertNil(zeroCost.value(forKey: 97)); XCTAssertEqual(zeroCost.value(forKey: 98), 98); XCTAssertEqual(zeroCost.value(forKey: 99), 99)

        let replacing = ImageDecodeCache<Int, Value>(maximumCost: 10, maximumCount: 2, maximumAge: 120)
        weak var old: Value?
        do { let v = Value(); old = v; XCTAssertTrue(replacing.insert(v, forKey: 1, cost: 9)) }
        XCTAssertNotNil(old)
        XCTAssertTrue(replacing.insert(Value(), forKey: 1, cost: 2))
        XCTAssertNil(old); XCTAssertEqual(replacing.totalCost, 2); XCTAssertEqual(replacing.count, 1)

        var now: TimeInterval = 0
        let aging = ImageDecodeCache<Int, Value>(maximumCost: 20, maximumCount: 4, maximumAge: 10, clock: { now })
        weak var first: Value?
        do { let v = Value(); first = v; aging.insert(v, forKey: 1, cost: 10) }
        now = 5; aging.insert(Value(), forKey: 2, cost: 10); XCTAssertNotNil(aging.value(forKey: 1))
        now = 10; XCTAssertNil(aging.value(forKey: 1)); XCTAssertNil(first); XCTAssertEqual(aging.count, 1); XCTAssertEqual(aging.totalCost, 10)
        now = 15; aging.removeExpired(); XCTAssertEqual(aging.count, 0); XCTAssertEqual(aging.totalCost, 0)

        weak var cached: Value?, weakCache: ImageDecodeCache<Int, Value>?
        do {
            let c = ImageDecodeCache<Int, Value>(maximumCost: 10, maximumCount: 4, maximumAge: 120)
            weakCache = c; let v = Value(); cached = v
            c.insert(v, forKey: 1, cost: 2); c.insert(Value(), forKey: 2, cost: 2); c.insert(Value(), forKey: 3, cost: 2)
        }
        XCTAssertNil(weakCache); XCTAssertNil(cached)

        now = 0
        var removed: [Int] = []
        var tracked: ImageDecodeCache<Int, Int>!
        tracked = ImageDecodeCache<Int, Int>(maximumCost: 10, maximumCount: 2, maximumAge: 10, clock: { now }, onRemove: { XCTAssertEqual(tracked.count, tracked.count); removed.append($0) })
        XCTAssertTrue(tracked.insert(1, forKey: 1, cost: 1)); XCTAssertTrue(tracked.insert(2, forKey: 2, cost: 1)); XCTAssertTrue(tracked.insert(3, forKey: 3, cost: 1))
        XCTAssertEqual(removed, [1])
        XCTAssertTrue(tracked.insert(4, forKey: 3, cost: 1)); XCTAssertEqual(removed, [1, 3])
        now = 11; XCTAssertNil(tracked.value(forKey: 2)); XCTAssertEqual(Set(removed), [1, 2, 3])
        var held: Int?
        XCTAssertNil(tracked.value(forKey: 3, whileHeld: { key, _ in held = key })); XCTAssertNil(held)
        XCTAssertTrue(tracked.insert(5, forKey: 5, cost: 1))
        XCTAssertEqual(tracked.value(forKey: 5, whileHeld: { key, _ in held = key }), 5); XCTAssertEqual(held, 5)

        var removedAll: [Int] = [], releasedAll = 0
        let purgeable = ImageDecodeCache<Int, Value>(maximumCost: 100, maximumCount: 10, maximumAge: 120, onRemove: { removedAll.append($0) })
        for k in 0 ..< 5 { purgeable.insert(Value { releasedAll += 1 }, forKey: k, cost: 10) }
        XCTAssertNotNil(purgeable.value(forKey: 2))
        purgeable.removeAll()
        XCTAssertEqual(releasedAll, 5); XCTAssertEqual(Set(removedAll), Set(0 ..< 5)); XCTAssertEqual(removedAll.count, 5)
        XCTAssertEqual(purgeable.count, 0); XCTAssertEqual(purgeable.totalCost, 0); XCTAssertNil(purgeable.value(forKey: 2))
        XCTAssertTrue(purgeable.insert(Value(), forKey: 7, cost: 100)); XCTAssertEqual(purgeable.totalCost, 100)
        purgeable.removeAll(); purgeable.removeAll(); XCTAssertEqual(purgeable.count, 0)
    }

    func testTimersHitLifetimeContentionAndConcurrentAdmission() {
        let idleExpired = expectation(description: "idle cache entry released")
        let idle = ImageDecodeCache<Int, Value>(maximumCost: 10, maximumCount: 1, maximumAge: 0.03)
        idle.insert(Value { idleExpired.fulfill() }, forKey: 1, cost: 10)
        wait(for: [idleExpired], timeout: 2)
        XCTAssertEqual(idle.count, 0); XCTAssertEqual(idle.totalCost, 0)

        let hitExpired = expectation(description: "read entry released by timer")
        let hitTimer = ImageDecodeCache<Int, Value>(maximumCost: 100, maximumCount: 10, maximumAge: 120, hitLifetime: 0.05)
        hitTimer.insert(Value { hitExpired.fulfill() }, forKey: 1, cost: 10)
        XCTAssertNotNil(hitTimer.value(forKey: 1))
        wait(for: [hitExpired], timeout: 2)
        XCTAssertEqual(hitTimer.count, 0)

        var now: TimeInterval = 0
        let hit = ImageDecodeCache<Int, Value>(maximumCost: 100, maximumCount: 10, maximumAge: 120, hitLifetime: 5, clock: { now })
        weak var read: Value?, unread: Value?
        do { let a = Value(), b = Value(); read = a; unread = b; hit.insert(a, forKey: 1, cost: 10); hit.insert(b, forKey: 2, cost: 10) }
        for step in [1.0, 5.9, 10.8] { now = step; XCTAssertNotNil(hit.value(forKey: 1)) }
        now = 15.9; hit.removeExpired()
        XCTAssertNil(read); XCTAssertNotNil(unread); XCTAssertEqual(hit.count, 1); XCTAssertEqual(hit.totalCost, 10)
        now = 120; hit.removeExpired(); XCTAssertNil(unread); XCTAssertEqual(hit.totalCost, 0)

        now = 0
        let bounded = ImageDecodeCache<Int, Value>(maximumCost: 100, maximumCount: 10, maximumAge: 8, hitLifetime: 5, clock: { now })
        bounded.insert(Value(), forKey: 1, cost: 10)
        for step in 1 ... 7 { now = TimeInterval(step); XCTAssertNotNil(bounded.value(forKey: 1)) }
        now = 8; XCTAssertNil(bounded.value(forKey: 1)); XCTAssertEqual(bounded.totalCost, 0)

        now = 0
        let fullAge = ImageDecodeCache<Int, Value>(maximumCost: 100, maximumCount: 10, maximumAge: 120, clock: { now })
        fullAge.insert(Value(), forKey: 1, cost: 10)
        now = 1; XCTAssertNotNil(fullAge.value(forKey: 1)); now = 100; fullAge.removeExpired(); XCTAssertNotNil(fullAge.value(forKey: 1))

        XCTAssertTrue(Thread.isMainThread)
        let contended = ImageDecodeCache<ComparisonKey, Int>(maximumCost: 64 * 1024 * 1024, maximumCount: 4, maximumAge: 120)
        let small = ComparisonKey(id: 1), large = ComparisonKey(id: 2)
        contended.insert(1, forKey: small, cost: 1024); contended.insert(2, forKey: large, cost: 31 * 1024 * 1024)
        let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let completed = expectation(description: "worker lookup")
        DispatchQueue.global().async {
            let comparing = ComparisonKey(id: large.id, compare: { started.signal(); XCTAssertEqual(release.wait(timeout: .now() + 1), .success) })
            XCTAssertEqual(contended.value(forKey: comparing), 2); completed.fulfill()
        }
        XCTAssertEqual(started.wait(timeout: .now() + 2), .success)
        XCTAssertNil(contended.value(forKey: small))
        release.signal()
        wait(for: [completed], timeout: 2)
        XCTAssertEqual(contended.value(forKey: small), 1); XCTAssertEqual(contended.count, 2); XCTAssertEqual(contended.totalCost, 31 * 1024 * 1024 + 1024)

        let concurrent = ImageDecodeCache<Int, Int>(maximumCost: 100, maximumCount: 8, maximumAge: 120)
        DispatchQueue.concurrentPerform(iterations: 1000) { i in
            concurrent.insert(i, forKey: i % 100, cost: i % 31)
            _ = concurrent.value(forKey: (i + 1) % 100)
            XCTAssertLessThanOrEqual(concurrent.count, 8); XCTAssertLessThanOrEqual(concurrent.totalCost, 100)
        }
        XCTAssertLessThanOrEqual(concurrent.count, 8); XCTAssertLessThanOrEqual(concurrent.totalCost, 100)
    }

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

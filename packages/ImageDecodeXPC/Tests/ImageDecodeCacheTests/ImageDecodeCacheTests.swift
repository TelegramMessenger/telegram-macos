import PlatformServices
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
        let lru = MemoryCache<String, Int>(maximumCost: 10, maximumCount: 10, maximumAge: 120)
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

        let zeroCost = MemoryCache<Int, Int>(maximumCost: 10, maximumCount: 2, maximumAge: 120)
        for v in 0 ..< 100 { XCTAssertTrue(zeroCost.insert(v, forKey: v, cost: 0)); XCTAssertLessThanOrEqual(zeroCost.count, 2); XCTAssertEqual(zeroCost.totalCost, 0) }
        XCTAssertNil(zeroCost.value(forKey: 97)); XCTAssertEqual(zeroCost.value(forKey: 98), 98); XCTAssertEqual(zeroCost.value(forKey: 99), 99)

        let replacing = MemoryCache<Int, Value>(maximumCost: 10, maximumCount: 2, maximumAge: 120)
        weak var old: Value?
        do { let v = Value(); old = v; XCTAssertTrue(replacing.insert(v, forKey: 1, cost: 9)) }
        XCTAssertNotNil(old)
        XCTAssertTrue(replacing.insert(Value(), forKey: 1, cost: 2))
        XCTAssertNil(old); XCTAssertEqual(replacing.totalCost, 2); XCTAssertEqual(replacing.count, 1)

        var now: TimeInterval = 0
        let aging = MemoryCache<Int, Value>(maximumCost: 20, maximumCount: 4, maximumAge: 10, clock: { now })
        weak var first: Value?
        do { let v = Value(); first = v; aging.insert(v, forKey: 1, cost: 10) }
        now = 5; aging.insert(Value(), forKey: 2, cost: 10); XCTAssertNotNil(aging.value(forKey: 1))
        now = 10; XCTAssertNil(aging.value(forKey: 1)); XCTAssertNil(first); XCTAssertEqual(aging.count, 1); XCTAssertEqual(aging.totalCost, 10)
        now = 15; aging.removeExpired(); XCTAssertEqual(aging.count, 0); XCTAssertEqual(aging.totalCost, 0)

        weak var cached: Value?, weakCache: MemoryCache<Int, Value>?
        do {
            let c = MemoryCache<Int, Value>(maximumCost: 10, maximumCount: 4, maximumAge: 120)
            weakCache = c; let v = Value(); cached = v
            c.insert(v, forKey: 1, cost: 2); c.insert(Value(), forKey: 2, cost: 2); c.insert(Value(), forKey: 3, cost: 2)
        }
        XCTAssertNil(weakCache); XCTAssertNil(cached)

        now = 0
        var removed: [Int] = []
        var tracked: MemoryCache<Int, Int>!
        tracked = MemoryCache<Int, Int>(maximumCost: 10, maximumCount: 2, maximumAge: 10, clock: { now }, onRemove: { XCTAssertEqual(tracked.count, tracked.count); removed.append($0) })
        XCTAssertTrue(tracked.insert(1, forKey: 1, cost: 1)); XCTAssertTrue(tracked.insert(2, forKey: 2, cost: 1)); XCTAssertTrue(tracked.insert(3, forKey: 3, cost: 1))
        XCTAssertEqual(removed, [1])
        XCTAssertTrue(tracked.insert(4, forKey: 3, cost: 1)); XCTAssertEqual(removed, [1, 3])
        now = 11; XCTAssertNil(tracked.value(forKey: 2)); XCTAssertEqual(Set(removed), [1, 2, 3])
        var held: Int?
        XCTAssertNil(tracked.value(forKey: 3, whileHeld: { key, _ in held = key })); XCTAssertNil(held)
        XCTAssertTrue(tracked.insert(5, forKey: 5, cost: 1))
        XCTAssertEqual(tracked.value(forKey: 5, whileHeld: { key, _ in held = key }), 5); XCTAssertEqual(held, 5)

        var removedAll: [Int] = [], releasedAll = 0
        let purgeable = MemoryCache<Int, Value>(maximumCost: 100, maximumCount: 10, maximumAge: 120, onRemove: { removedAll.append($0) })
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
        let idle = MemoryCache<Int, Value>(maximumCost: 10, maximumCount: 1, maximumAge: 0.03)
        idle.insert(Value { idleExpired.fulfill() }, forKey: 1, cost: 10)
        wait(for: [idleExpired], timeout: 2)
        XCTAssertEqual(idle.count, 0); XCTAssertEqual(idle.totalCost, 0)

        let hitExpired = expectation(description: "read entry released by timer")
        let hitTimer = MemoryCache<Int, Value>(maximumCost: 100, maximumCount: 10, maximumAge: 120, hitLifetime: 0.05)
        hitTimer.insert(Value { hitExpired.fulfill() }, forKey: 1, cost: 10)
        XCTAssertNotNil(hitTimer.value(forKey: 1))
        wait(for: [hitExpired], timeout: 2)
        XCTAssertEqual(hitTimer.count, 0)

        var now: TimeInterval = 0
        let hit = MemoryCache<Int, Value>(maximumCost: 100, maximumCount: 10, maximumAge: 120, hitLifetime: 5, clock: { now })
        weak var read: Value?, unread: Value?
        do { let a = Value(), b = Value(); read = a; unread = b; hit.insert(a, forKey: 1, cost: 10); hit.insert(b, forKey: 2, cost: 10) }
        for step in [1.0, 5.9, 10.8] { now = step; XCTAssertNotNil(hit.value(forKey: 1)) }
        now = 15.9; hit.removeExpired()
        XCTAssertNil(read); XCTAssertNotNil(unread); XCTAssertEqual(hit.count, 1); XCTAssertEqual(hit.totalCost, 10)
        now = 120; hit.removeExpired(); XCTAssertNil(unread); XCTAssertEqual(hit.totalCost, 0)

        now = 0
        let bounded = MemoryCache<Int, Value>(maximumCost: 100, maximumCount: 10, maximumAge: 8, hitLifetime: 5, clock: { now })
        bounded.insert(Value(), forKey: 1, cost: 10)
        for step in 1 ... 7 { now = TimeInterval(step); XCTAssertNotNil(bounded.value(forKey: 1)) }
        now = 8; XCTAssertNil(bounded.value(forKey: 1)); XCTAssertEqual(bounded.totalCost, 0)

        now = 0
        let fullAge = MemoryCache<Int, Value>(maximumCost: 100, maximumCount: 10, maximumAge: 120, clock: { now })
        fullAge.insert(Value(), forKey: 1, cost: 10)
        now = 1; XCTAssertNotNil(fullAge.value(forKey: 1)); now = 100; fullAge.removeExpired(); XCTAssertNotNil(fullAge.value(forKey: 1))

        XCTAssertTrue(Thread.isMainThread)
        let contended = MemoryCache<ComparisonKey, Int>(maximumCost: 64 * 1024 * 1024, maximumCount: 4, maximumAge: 120, waitsOnMainThread: false)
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

        let concurrent = MemoryCache<Int, Int>(maximumCost: 100, maximumCount: 8, maximumAge: 120)
        DispatchQueue.concurrentPerform(iterations: 1000) { i in
            concurrent.insert(i, forKey: i % 100, cost: i % 31)
            _ = concurrent.value(forKey: (i + 1) % 100)
            XCTAssertLessThanOrEqual(concurrent.count, 8); XCTAssertLessThanOrEqual(concurrent.totalCost, 100)
        }
        XCTAssertLessThanOrEqual(concurrent.count, 8); XCTAssertLessThanOrEqual(concurrent.totalCost, 100)
    }

    private func expect(_ cache: MemoryCache<Int, Value>, kept: [Int] = [], gone: [Int] = [], count: Int? = nil, cost: Int? = nil, sweeping: Bool? = nil, line: UInt = #line) {
        for key in kept { XCTAssertNotNil(cache.value(forKey: key), "\(key)", line: line) }
        for key in gone { XCTAssertNil(cache.value(forKey: key), "\(key)", line: line) }
        if let count { XCTAssertEqual(cache.count, count, line: line) }
        if let cost { XCTAssertEqual(cache.totalCost, cost, line: line) }
        if let sweeping { XCTAssertEqual(cache.isSweeping, sweeping, line: line) }
    }

    func testCountLimitFollowsUseWithAConstantClockAndZeroKeepsNothing() {
        let cache = MemoryCache<Int, Value>(maximumCount: 2, expiresOnUse: false, clock: { 0 })
        let first = Value(), replacement = Value()
        cache.insert(first, forKey: 1)
        cache.insert(Value(), forKey: 2)
        XCTAssertTrue(cache.value(forKey: 1) === first)
        cache.insert(Value(), forKey: 3)
        expect(cache, gone: [2])
        cache.insert(replacement, forKey: 1)
        cache.insert(Value(), forKey: 4)
        expect(cache, gone: [3])
        XCTAssertTrue(cache.value(forKey: 1) === replacement)
        expect(cache, count: 2, sweeping: false)

        let empty = MemoryCache<Int, Value>(maximumCount: 0, idleTimeout: 1, expiresOnUse: false, sweepInterval: 60)
        empty.insert(Value(), forKey: 1)
        expect(empty, gone: [1], sweeping: false)
    }

    func testSweepEndsWithTheLastEntryAndRunsOnItsQueue() {
        var now: TimeInterval = 1000
        let idle = MemoryCache<Int, Value>(maximumCount: 64, idleTimeout: 600, expiresOnUse: false, sweepInterval: 60, clock: { now })
        idle.insert(Value(), forKey: 1)
        idle.insert(Value(), forKey: 2)
        expect(idle, sweeping: true)
        now += 400
        expect(idle, kept: [2])
        now += 300
        idle.removeExpired()
        expect(idle, kept: [2], gone: [1], sweeping: true)
        now += 600
        idle.removeExpired()
        expect(idle, count: 0, sweeping: false)
        idle.insert(Value(), forKey: 3)
        expect(idle, sweeping: true)
        idle.removeAll()
        expect(idle, count: 0, sweeping: false)

        let queue = DispatchQueue(label: "memory-cache-test"), key = DispatchSpecificKey<Int>(), tick = expectation(description: "idle sweep")
        queue.setSpecific(key: key, value: 1)
        now = 0
        let swept = MemoryCache<Int, Value>(maximumCount: 8, idleTimeout: 1, expiresOnUse: false, sweepInterval: 0.05, sweepQueue: queue, clock: {
            XCTAssertEqual(DispatchQueue.getSpecific(key: key), 1)
            if now > 0 { tick.fulfill() }
            return now
        })
        queue.sync {
            swept.insert(Value(), forKey: 1)
            now = 5
        }
        wait(for: [tick], timeout: 2)
        queue.sync { expect(swept, count: 0, sweeping: false) }
    }

    func testOversizedReplacedUnusedAndConcurrentEntriesKeepTheCostRight() {
        let oversized = MemoryCache<Int, Value>(maximumCost: 10, expiresOnUse: false, keepsOversized: true)
        for key in 1 ... 3 { oversized.insert(Value(), forKey: key, cost: key + 1) }
        expect(oversized, kept: [1])
        oversized.insert(Value(), forKey: 4, cost: 8)
        expect(oversized, gone: [2, 3], cost: 10)
        oversized.insert(Value(), forKey: 5, cost: .max)
        expect(oversized, kept: [5], cost: .max)
        oversized.insert(Value(), forKey: 6, cost: 2)
        expect(oversized, gone: [5], cost: 2)

        let replaced = MemoryCache<Int, Value>(maximumCost: 10, expiresOnUse: false, keepsOversized: true)
        replaced.insert(Value(), forKey: 1, cost: 2)
        replaced.insert(Value(), forKey: 2, cost: 3)
        replaced.insert(Value(), forKey: 3, cost: 4, replacing: 1)
        expect(replaced, gone: [1], cost: 7)
        let newest = Value()
        replaced.insert(newest, forKey: 3, cost: 1)
        expect(replaced, kept: [2], cost: 4)
        XCTAssertTrue(replaced.value(forKey: 3) === newest)
        replaced.removeAll()
        expect(replaced, cost: 0)

        var held: Value? = Value()
        let unused = MemoryCache<Int, Value>(maximumCost: 10, idleTimeout: 300, unusedTimeout: 60, isHeld: { $0 === held }, expiresOnUse: false, keepsOversized: true, sweepInterval: 30, clock: { 0 })
        unused.insert(held!, forKey: 1, cost: 3)
        unused.insert(Value(), forKey: 2, cost: 4)
        unused.removeExpired(now: 59)
        expect(unused, cost: 7)
        unused.removeExpired(now: 60)
        expect(unused, gone: [2], cost: 3)
        unused.removeExpired(now: 299)
        XCTAssertTrue(unused.value(forKey: 1) === held)
        unused.insert(Value(), forKey: 3, cost: 4)
        held = nil
        unused.removeExpired(now: 60)
        expect(unused, cost: 0)
        held = Value()
        unused.insert(held!, forKey: 4, cost: 3)
        unused.removeExpired(now: 300)
        expect(unused, cost: 0, sweeping: false)

        let concurrent = MemoryCache<Int, Value>(maximumCost: 64, expiresOnUse: false, keepsOversized: true)
        DispatchQueue.concurrentPerform(iterations: 512) { index in
            concurrent.insert(Value(), forKey: index % 32, cost: 2)
            _ = concurrent.value(forKey: index % 32)
        }
        expect(concurrent, kept: Array(0 ..< 32), cost: 64)
    }

    func testNestedLookupPropagatesMissAndRestoresOuterScope() {
        let outer = ImageDecodeCacheLookup.perform {
            XCTAssertTrue(ImageDecodeCacheLookup.isActive)
            XCTAssertFalse(ImageDecodeCacheLookup.hasMissed)
            let inner = ImageDecodeCacheLookup.perform {
                ImageDecodeCacheLookup.recordMiss()
                return 42
            }
            XCTAssertEqual(inner.value, 42)
            XCTAssertTrue(inner.missed)
            XCTAssertTrue(ImageDecodeCacheLookup.hasMissed)
            XCTAssertFalse(ImageDecodeCacheLookup.perform { 0 }.missed)
            XCTAssertTrue(ImageDecodeCacheLookup.hasMissed)
        }
        XCTAssertTrue(outer.missed)
        XCTAssertFalse(ImageDecodeCacheLookup.isActive)
        XCTAssertFalse(ImageDecodeCacheLookup.hasMissed)
    }

    func testWorkerMissDoesNotChangeCallerLookup() {
        let finished = expectation(description: "worker lookup")
        let caller = ImageDecodeCacheLookup.perform {
            Thread.detachNewThread {
                XCTAssertFalse(ImageDecodeCacheLookup.isActive)
                XCTAssertTrue(ImageDecodeCacheLookup.perform { ImageDecodeCacheLookup.recordMiss() }.missed)
                XCTAssertFalse(ImageDecodeCacheLookup.isActive)
                finished.fulfill()
            }
            wait(for: [finished], timeout: 2)
            XCTAssertTrue(ImageDecodeCacheLookup.isActive)
        }
        XCTAssertFalse(caller.missed)
    }
}

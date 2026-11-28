import XCTest
@testable import ImageDecodeXPC

final class ImageDecodeCacheTests: XCTestCase {
    private struct ComparisonKey: Hashable {
        let id: Int
        var compare: (() -> Void)?

        static func == (lhs: Self, rhs: Self) -> Bool {
            guard lhs.id == rhs.id else { return false }
            (lhs.compare ?? rhs.compare)?()
            return true
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(id)
        }
    }

    private final class Value {
        let onDeinit: () -> Void
        init(onDeinit: @escaping () -> Void = {}) { self.onDeinit = onDeinit }
        deinit { onDeinit() }
    }

    func testCostEvictsLeastRecentlyUsedValuesBeforeAdmission() {
        let cache = ImageDecodeCache<String, Int>(maximumCost: 10, maximumCount: 10, maximumAge: 120)
        XCTAssertTrue(cache.insert(1, forKey: "a", cost: 4))
        XCTAssertTrue(cache.insert(2, forKey: "b", cost: 4))
        XCTAssertEqual(cache.value(forKey: "a"), 1)
        XCTAssertTrue(cache.insert(3, forKey: "c", cost: 6))
        XCTAssertNil(cache.value(forKey: "b"))
        XCTAssertEqual(cache.value(forKey: "a"), 1)
        XCTAssertEqual(cache.value(forKey: "c"), 3)
        XCTAssertEqual(cache.totalCost, 10)
        XCTAssertEqual(cache.count, 2)
        XCTAssertFalse(cache.insert(4, forKey: "tooLarge", cost: 11))
        XCTAssertFalse(cache.insert(5, forKey: "negative", cost: -1))
        XCTAssertEqual(cache.totalCost, 10)
        XCTAssertEqual(cache.count, 2)
    }

    func testCountBoundAlsoAppliesToZeroCostEntries() {
        let cache = ImageDecodeCache<Int, Int>(maximumCost: 10, maximumCount: 2, maximumAge: 120)
        for value in 0 ..< 100 {
            XCTAssertTrue(cache.insert(value, forKey: value, cost: 0))
            XCTAssertLessThanOrEqual(cache.count, 2)
            XCTAssertEqual(cache.totalCost, 0)
        }
        XCTAssertNil(cache.value(forKey: 97))
        XCTAssertEqual(cache.value(forKey: 98), 98)
        XCTAssertEqual(cache.value(forKey: 99), 99)
    }

    func testReplacementReleasesOldValueAndCorrectsCost() {
        let cache = ImageDecodeCache<Int, Value>(maximumCost: 10, maximumCount: 2, maximumAge: 120)
        weak var old: Value?
        do {
            let value = Value()
            old = value
            XCTAssertTrue(cache.insert(value, forKey: 1, cost: 9))
        }
        XCTAssertNotNil(old)
        XCTAssertTrue(cache.insert(Value(), forKey: 1, cost: 2))
        XCTAssertNil(old)
        XCTAssertEqual(cache.totalCost, 2)
        XCTAssertEqual(cache.count, 1)
    }

    func testAgeExpiresEvenFrequentlyReadEntriesAndReleasesStorage() {
        var now: TimeInterval = 0
        let cache = ImageDecodeCache<Int, Value>(maximumCost: 20, maximumCount: 4, maximumAge: 10, clock: { now })
        weak var first: Value?
        do {
            let value = Value()
            first = value
            cache.insert(value, forKey: 1, cost: 10)
        }
        now = 5
        cache.insert(Value(), forKey: 2, cost: 10)
        XCTAssertNotNil(cache.value(forKey: 1))
        now = 10
        XCTAssertNil(cache.value(forKey: 1))
        XCTAssertNil(first)
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.totalCost, 10)
        now = 15
        cache.removeExpired()
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(cache.totalCost, 0)
    }

    func testIdleTimerEvictsWithoutAnotherCacheAccess() {
        let expired = expectation(description: "idle cache entry released")
        let cache = ImageDecodeCache<Int, Value>(maximumCost: 10, maximumCount: 1, maximumAge: 0.03)
        cache.insert(Value(onDeinit: { expired.fulfill() }), forKey: 1, cost: 10)
        wait(for: [expired], timeout: 2)
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(cache.totalCost, 0)
    }

    func testCacheDeinitReleasesLinkedEntriesAndTimerDoesNotRetainIt() {
        weak var cached: Value?
        weak var weakCache: ImageDecodeCache<Int, Value>?
        do {
            let cache = ImageDecodeCache<Int, Value>(maximumCost: 10, maximumCount: 4, maximumAge: 120)
            weakCache = cache
            let value = Value()
            cached = value
            cache.insert(value, forKey: 1, cost: 2)
            cache.insert(Value(), forKey: 2, cost: 2)
            cache.insert(Value(), forKey: 3, cost: 2)
        }
        XCTAssertNil(weakCache)
        XCTAssertNil(cached)
    }

    func testMainLookupDoesNotWaitForWorkerPayloadComparison() {
        XCTAssertTrue(Thread.isMainThread)
        let cache = ImageDecodeCache<ComparisonKey, Int>(maximumCost: 64 * 1024 * 1024, maximumCount: 4, maximumAge: 120)
        let small = ComparisonKey(id: 1)
        let large = ComparisonKey(id: 2)
        cache.insert(1, forKey: small, cost: 1024)
        cache.insert(2, forKey: large, cost: 31 * 1024 * 1024)
        let comparisonStarted = DispatchSemaphore(value: 0)
        let releaseComparison = DispatchSemaphore(value: 0)
        let completed = expectation(description: "worker cache lookup completes")
        DispatchQueue.global().async {
            let comparing = ComparisonKey(id: large.id, compare: {
                comparisonStarted.signal()
                XCTAssertEqual(releaseComparison.wait(timeout: .now() + 1), .success)
            })
            XCTAssertEqual(cache.value(forKey: comparing), 2)
            completed.fulfill()
        }
        XCTAssertEqual(comparisonStarted.wait(timeout: .now() + 2), .success)
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertNil(cache.value(forKey: small))
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
        releaseComparison.signal()
        wait(for: [completed], timeout: 2)
        XCTAssertEqual(cache.value(forKey: small), 1)
        XCTAssertEqual(cache.count, 2)
        XCTAssertEqual(cache.totalCost, 31 * 1024 * 1024 + 1024)
        print("IMAGE_CACHE_CONTENTION mainLookup=\(elapsed)ms")
    }

    func testConcurrentAdmissionCannotExceedEitherBound() {
        let cache = ImageDecodeCache<Int, Int>(maximumCost: 100, maximumCount: 8, maximumAge: 120)
        DispatchQueue.concurrentPerform(iterations: 1000) { index in
            cache.insert(index, forKey: index % 100, cost: index % 31)
            _ = cache.value(forKey: (index + 1) % 100)
            XCTAssertLessThanOrEqual(cache.count, 8)
            XCTAssertLessThanOrEqual(cache.totalCost, 100)
        }
        XCTAssertLessThanOrEqual(cache.count, 8)
        XCTAssertLessThanOrEqual(cache.totalCost, 100)
    }

    func testRemovalsAreReportedAfterEvictionReplacementAndExpiry() {
        var now: TimeInterval = 0
        var removed: [Int] = []
        var cache: ImageDecodeCache<Int, Int>!
        cache = ImageDecodeCache<Int, Int>(maximumCost: 10, maximumCount: 2, maximumAge: 10, clock: { now }, onRemove: { key in
            XCTAssertEqual(cache.count, cache.count)
            removed.append(key)
        })
        XCTAssertTrue(cache.insert(1, forKey: 1, cost: 1))
        XCTAssertTrue(cache.insert(2, forKey: 2, cost: 1))
        XCTAssertTrue(cache.insert(3, forKey: 3, cost: 1))
        XCTAssertEqual(removed, [1])
        XCTAssertTrue(cache.insert(4, forKey: 3, cost: 1))
        XCTAssertEqual(removed, [1, 3])
        now = 11
        XCTAssertNil(cache.value(forKey: 2))
        XCTAssertEqual(Set(removed), [1, 2, 3])
        var held: Int?
        XCTAssertNil(cache.value(forKey: 3, whileHeld: { key, _ in held = key }))
        XCTAssertNil(held)
        XCTAssertTrue(cache.insert(5, forKey: 5, cost: 1))
        XCTAssertEqual(cache.value(forKey: 5, whileHeld: { key, _ in held = key }), 5)
        XCTAssertEqual(held, 5)
    }
}

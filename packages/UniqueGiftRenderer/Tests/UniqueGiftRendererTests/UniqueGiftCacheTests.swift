import XCTest
@testable import UniqueGiftRenderer

final class UniqueGiftCacheTests: XCTestCase {
    private final class Glyph {}

    func testGlyphLookupAndReplacementRefreshRecencyEvenWithAConstantClock() {
        let cache = UniqueGiftGlyphStore<Glyph>(capacity: 2, idleTimeout: .infinity, clock: { 0 })
        let first = Glyph()
        let replacement = Glyph()
        cache.insert(first, forKey: 1)
        cache.insert(Glyph(), forKey: 2)
        XCTAssertTrue(cache.value(forKey: 1) === first)
        cache.insert(Glyph(), forKey: 3)
        XCTAssertNil(cache.value(forKey: 2))
        cache.insert(replacement, forKey: 1)
        cache.insert(Glyph(), forKey: 4)
        XCTAssertNil(cache.value(forKey: 3))
        XCTAssertTrue(cache.value(forKey: 1) === replacement)
        XCTAssertEqual(cache.count, 2)
        XCTAssertFalse(cache.isSweeping)
    }

    func testZeroCapacityNeverRetainsAGlyphOrStartsATimer() {
        let cache = UniqueGiftGlyphStore<Glyph>(capacity: 0, idleTimeout: 1)
        cache.insert(Glyph(), forKey: 1)
        XCTAssertNil(cache.value(forKey: 1))
        XCTAssertFalse(cache.isSweeping)
    }

    func testIdleGlyphsExpireAndTheSweepStopsWhenEmpty() {
        var now: TimeInterval = 1000
        let cache = UniqueGiftGlyphStore<Glyph>(capacity: 64, idleTimeout: 600, clock: { now })
        let glyph = Glyph()
        cache.insert(glyph, forKey: 1)
        cache.insert(glyph, forKey: 2)
        XCTAssertTrue(cache.isSweeping)
        now += 400
        XCTAssertNotNil(cache.value(forKey: 2))
        now += 300
        cache.removeExpired()
        XCTAssertNil(cache.value(forKey: 1))
        XCTAssertNotNil(cache.value(forKey: 2))
        XCTAssertTrue(cache.isSweeping)
        now += 600
        cache.removeExpired()
        XCTAssertEqual(cache.count, 0)
        XCTAssertFalse(cache.isSweeping)
        cache.insert(glyph, forKey: 3)
        XCTAssertTrue(cache.isSweeping)
        cache.removeAll()
        XCTAssertEqual(cache.count, 0)
        XCTAssertFalse(cache.isSweeping)
    }

    func testTheSweepTimerRunsOnItsQueue() {
        let queue = DispatchQueue(label: "glyph-cache-test")
        let key = DispatchSpecificKey<Int>()
        queue.setSpecific(key: key, value: 1)
        let tick = expectation(description: "idle sweep")
        var now: TimeInterval = 0
        let cache = UniqueGiftGlyphStore<Glyph>(capacity: 8, idleTimeout: 1, sweepInterval: 0.05, queue: queue, clock: {
            XCTAssertEqual(DispatchQueue.getSpecific(key: key), 1)
            if now > 0 { tick.fulfill() }
            return now
        })
        queue.sync {
            cache.insert(Glyph(), forKey: 1)
            now = 5
        }
        wait(for: [tick], timeout: 2)
        queue.sync {
            XCTAssertEqual(cache.count, 0)
            XCTAssertFalse(cache.isSweeping)
        }
    }

    func testReplacingAPlaceholderAndOverwritingAnImageChargeOnlyTheNewCost() {
        let cache = UniqueGiftImageCache<UniqueGiftBackgroundRequest<String>, Data>(costLimit: 10)
        let geometry = UniqueGiftBackgroundGeometry.item(size: CGSize(width: 60, height: 60), giftCenterY: 30, cornerRadius: 0)
        let colors = UniqueGiftColors(centerRGB: 1, edgeRGB: 2, patternRGB: 3)
        func key(_ glyph: Int64?, _ space: String) -> UniqueGiftBackgroundRequest<String> {
            .init(geometry: geometry, colors: colors, glyphId: glyph, scale: 2, renderSpace: space)
        }
        let plain = key(nil, "P3"), full = key(7, "P3"), other = key(nil, "sRGB")
        cache.storeBackground(Data([1, 2]), for: plain, cost: 2)
        cache.storeBackground(Data([3, 4, 5]), for: other, cost: 3)
        XCTAssertNil(cache.background(for: full, byteCost: \.count) { nil })
        XCTAssertEqual(cache.value(forKey: plain), Data([1, 2]))
        let image = Data([6, 7, 8, 9])
        XCTAssertEqual(cache.background(for: full, byteCost: \.count) { image }, image)
        XCTAssertEqual(cache.background(for: full, byteCost: \.count) { XCTFail(); return nil }, image)
        XCTAssertNil(cache.value(forKey: plain))
        XCTAssertEqual(cache.totalCost, 7)
        cache.storeBackground(Data([0]), for: full, cost: 1)
        XCTAssertEqual(cache.totalCost, 4)
        XCTAssertEqual(cache.value(forKey: full), Data([0]))
        XCTAssertEqual(cache.value(forKey: other), Data([3, 4, 5]))
        cache.removeAll()
        XCTAssertEqual(cache.totalCost, 0)
    }

    func testEvictionHonorsCostAndKeepsTheNewestOversizedImage() {
        let cache = UniqueGiftImageCache<Int, Glyph>(costLimit: 10)
        cache.insert(Glyph(), forKey: 1, cost: 2)
        cache.insert(Glyph(), forKey: 2, cost: 3)
        cache.insert(Glyph(), forKey: 3, cost: 4)
        XCTAssertNotNil(cache.value(forKey: 1))
        cache.insert(Glyph(), forKey: 4, cost: 8)
        XCTAssertNil(cache.value(forKey: 2))
        XCTAssertNil(cache.value(forKey: 3))
        XCTAssertEqual(cache.totalCost, 10)
        cache.insert(Glyph(), forKey: 5, cost: Int.max)
        XCTAssertEqual(cache.totalCost, Int.max)
        XCTAssertNotNil(cache.value(forKey: 5))
        cache.insert(Glyph(), forKey: 6, cost: 2)
        XCTAssertNil(cache.value(forKey: 5))
        XCTAssertEqual(cache.totalCost, 2)
    }

    func testUnusedImagesExpireEarlyAndDisplayedImagesRespectTheFullTimeout() {
        var displayed: Glyph? = Glyph()
        let cache = UniqueGiftImageCache<Int, Glyph>(costLimit: 10, idleTimeout: 300, unusedIdleTimeout: 60, isHeld: isHeldElsewhere, sweepInterval: 30, clock: { 0 })
        cache.insert(displayed!, forKey: 1, cost: 3)
        cache.insert(Glyph(), forKey: 2, cost: 4)
        cache.removeExpired(now: 59)
        XCTAssertEqual(cache.totalCost, 7)
        cache.removeExpired(now: 60)
        XCTAssertEqual(cache.totalCost, 3)
        XCTAssertNil(cache.value(forKey: 2))
        cache.removeExpired(now: 299)
        XCTAssertTrue(cache.value(forKey: 1) === displayed)
        cache.insert(Glyph(), forKey: 3, cost: 4)
        withExtendedLifetime(displayed) {}
        displayed = nil
        cache.removeExpired(now: 60)
        XCTAssertEqual(cache.totalCost, 0)
        let held = Glyph()
        cache.insert(held, forKey: 4, cost: 3)
        cache.removeExpired(now: 300)
        withExtendedLifetime(held) {}
        XCTAssertEqual(cache.totalCost, 0)
        XCTAssertFalse(cache.isSweeping)
    }

    func testConcurrentStoresAndLookupsKeepTheCostOfEachKeyOnce() {
        let cache = UniqueGiftImageCache<Int, Glyph>(costLimit: 64)
        DispatchQueue.concurrentPerform(iterations: 512) { index in
            cache.insert(Glyph(), forKey: index % 32, cost: 2)
            _ = cache.value(forKey: index % 32)
        }
        XCTAssertEqual(cache.totalCost, 64)
        for key in 0 ..< 32 {
            XCTAssertNotNil(cache.value(forKey: key))
        }
    }
}

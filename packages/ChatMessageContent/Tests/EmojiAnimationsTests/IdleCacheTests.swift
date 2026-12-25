import Foundation
import XCTest
@testable import EmojiAnimations

final class IdleCacheTests: XCTestCase {
    private var now: TimeInterval = 1000

    private func payloads() -> DicePayloadCache {
        return DicePayloadCache(sweepInterval: 3600, clock: { self.now })
    }

    private func store(_ size: Int, _ key: String, in cache: DicePayloadCache) {
        XCTAssertEqual(cache.value(forKey: key, load: { Data(count: size) })?.count, size)
    }

    func testPayloadsOverTheByteLimitPushOutTheLeastRecentlyUsedOne() {
        let cache = payloads(), quarter = 1024 * 1024
        for key in ["a", "b", "c", "d"] { store(quarter, key, in: cache) }
        XCTAssertNotNil(cache.cachedValue(forKey: "a"))
        store(quarter, "e", in: cache)
        XCTAssertEqual(["a", "b", "c", "d", "e"].filter { cache.cachedValue(forKey: $0) != nil }, ["a", "c", "d", "e"])
        store(2 * quarter, "f", in: cache)
        XCTAssertEqual(["a", "c", "d", "e", "f"].filter { cache.cachedValue(forKey: $0) != nil }, ["d", "e", "f"])
    }

    func testTheCacheKeepsAtMost256Payloads() {
        let cache = payloads()
        for index in 0 ..< 256 { store(1, "\(index)", in: cache) }
        XCTAssertNotNil(cache.cachedValue(forKey: "0"))
        store(1, "256", in: cache)
        XCTAssertEqual((0 ... 256).filter { cache.cachedValue(forKey: "\($0)") == nil }, [1])
    }

    func testAPayloadOverTheLimitIsDeliveredButNotKept() {
        let cache = payloads(), limit = 4 * 1024 * 1024
        store(1, "small", in: cache)
        store(limit + 1, "large", in: cache)
        store(0, "empty", in: cache)
        XCTAssertNil(cache.value(forKey: "missing", load: { nil }))
        XCTAssertNil(cache.cachedValue(forKey: "large"))
        XCTAssertNil(cache.cachedValue(forKey: "empty"))
        XCTAssertNotNil(cache.cachedValue(forKey: "small"))
        store(limit, "full", in: cache)
        XCTAssertNotNil(cache.cachedValue(forKey: "full"))
        XCTAssertNil(cache.cachedValue(forKey: "small"))
    }

    func testAPayloadLeavesAfterSixtySecondsWithoutAReader() {
        let cache = payloads()
        store(1, "a", in: cache)
        now += 59
        XCTAssertNotNil(cache.cachedValue(forKey: "a"))
        now += 59
        XCTAssertNotNil(cache.value(forKey: "a", load: { XCTFail("read again"); return nil }))
        now += 60
        XCTAssertNil(cache.cachedValue(forKey: "a"))
    }

    func testExpiredPayloadsGiveTheirBytesBack() {
        let cache = payloads(), limit = 4 * 1024 * 1024
        store(limit, "old", in: cache)
        now += 60
        XCTAssertEqual(cache.value(forKey: "a") { cache.value(forKey: "a") { Data(count: limit / 2) } }?.count, limit / 2)
        store(limit / 2, "b", in: cache)
        XCTAssertEqual(["old", "a", "b"].filter { cache.cachedValue(forKey: $0) != nil }, ["a", "b"])
    }

    func testAReadThatOverlapsAPurgeIsNotKept() {
        let cache = payloads()
        XCTAssertEqual(cache.value(forKey: "a", load: { cache.removeAll(); return Data([1]) }), Data([1]))
        XCTAssertNil(cache.cachedValue(forKey: "a"))
        store(1, "a", in: cache)
        XCTAssertNotNil(cache.cachedValue(forKey: "a"))
    }

    private func items(_ capacity: Int) -> IdleItemCache<Int> {
        return IdleItemCache(capacity: capacity, idleTimeout: 10, sweepInterval: 3600, clock: { self.now })
    }

    func testItemsOverTheCapacityPushOutTheLeastRecentlyUsedOne() {
        let cache = items(2)
        for (key, value) in [("a", 1), ("b", 2)] { cache.set([key: value]) }
        XCTAssertEqual(cache.value(forKey: "a"), 1)
        cache.set(["c": 3])
        XCTAssertEqual(cache.values(forKeys: ["a", "b", "c"]), ["a": 1, "c": 3])
    }

    func testAnItemLeavesAfterTheIdleTimeWithoutAReader() {
        let cache = items(4)
        cache.set(["a": 1, "b": 2])
        now += 9
        XCTAssertEqual(cache.value(forKey: "a"), 1)
        now += 1
        XCTAssertEqual(cache.values(forKeys: ["a", "b"]), ["a": 1])
        now += 10
        XCTAssertNil(cache.value(forKey: "a"))
    }

    func testAResultFromBeforeAPurgeIsNotStored() {
        let cache = items(4)
        cache.set(["d:a": 1, "e:a": 2])
        var generation = cache.currentGeneration
        cache.removeAll(where: { $0.hasPrefix("e:") })
        cache.set(["e:a": 3], ifGeneration: generation)
        XCTAssertEqual(cache.values(forKeys: ["d:a", "e:a"]), ["d:a": 1])
        generation = cache.currentGeneration
        cache.set(["e:a": 3], ifGeneration: generation)
        XCTAssertEqual(cache.values(forKeys: ["d:a", "e:a"]), ["d:a": 1, "e:a": 3])
        cache.removeAll()
        cache.set(["d:a": 4], ifGeneration: generation)
        XCTAssertEqual(cache.values(forKeys: ["d:a", "e:a"]), [:])
    }

    private final class State {}

    private final class Run {
        var now: TimeInterval = 0
        var checks: [(at: TimeInterval, run: () -> Void)] = []
        var mayRelease = true
        var loads = 0
        var released: [State] = []
        lazy var holder = IdleReleaseHolder<State>(
            idleTimeout: 300, clock: { [unowned self] in self.now },
            schedule: { [unowned self] delay, action in self.checks.append((self.now + delay, action)) },
            canRelease: { [unowned self] in self.mayRelease },
            load: { [unowned self] in self.loads += 1; return State() },
            release: { [unowned self] in self.released.append($0) })

        func advance(to time: TimeInterval) {
            now = time
            let due = checks.filter { $0.at <= time }
            checks.removeAll { $0.at <= time }
            for check in due { check.run() }
        }
    }

    func testTheStateIsReleasedOnlyAfterItsLastUserWasGoneForTheIdleTime() throws {
        let run = Run(), state = try XCTUnwrap(run.holder.acquire())
        XCTAssertTrue(run.holder.acquire() === state)
        run.holder.relinquish()
        run.advance(to: 1000)
        XCTAssertTrue(run.checks.isEmpty)
        run.holder.relinquish()
        run.advance(to: 1299)
        XCTAssertTrue(run.holder.isLoaded)
        run.advance(to: 1300)
        XCTAssertTrue(run.released.first === state)
        XCTAssertFalse(run.holder.isLoaded)
        XCTAssertFalse(try XCTUnwrap(run.holder.acquire()) === state)
        XCTAssertEqual(run.loads, 2)
    }

    func testARestartedIdleTimeAndAnActiveAppDelayTheRelease() {
        let run = Run()
        run.holder.touch()
        run.advance(to: 200)
        run.holder.restartIdleWindow()
        run.advance(to: 300)
        XCTAssertEqual(run.checks.map(\.at), [500])
        run.mayRelease = false
        run.advance(to: 500)
        XCTAssertEqual(run.checks.map(\.at), [800])
        XCTAssertTrue(run.holder.isLoaded)
        run.mayRelease = true
        run.advance(to: 800)
        XCTAssertEqual(run.released.count, 1)
        XCTAssertTrue(run.checks.isEmpty)
    }

    func testAClosedHolderHandsTheStateOverOnceAndLoadsNoMore() throws {
        let run = Run(), state = try XCTUnwrap(run.holder.acquire())
        run.holder.relinquish()
        XCTAssertTrue(run.holder.close() === state)
        XCTAssertTrue(run.holder.isClosed)
        XCTAssertNil(run.holder.close())
        XCTAssertNil(run.holder.acquire())
        run.advance(to: 300)
        XCTAssertTrue(run.released.isEmpty)
        XCTAssertEqual(run.loads, 1)
    }
}

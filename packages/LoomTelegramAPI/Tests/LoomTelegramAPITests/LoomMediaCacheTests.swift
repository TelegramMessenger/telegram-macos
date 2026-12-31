import XCTest
import LoomTelegramAPI

final class LoomMediaCacheTests: XCTestCase {
    func testEvictionExpiryPeekRecencyAndZeroCapacity() {
        final class Request { var value = 0 }
        let pages = LoomMediaCache<Int, Request>(capacity: 6)
        let pinned = pages.store(Request(), for: 1), second = pages.store(Request(), for: 2)
        for id in 3...7 { pages.store(Request(), for: id) }
        XCTAssertNil(pages.item(1))
        pinned.value = 42
        XCTAssertTrue(pinned.value == 42 && pages.item(2) === second)
        pages.store(Request(), for: 1)
        XCTAssertTrue(pages.item(3) == nil && pages.item(2) === second)
        pages.reset()
        XCTAssertNil(pages.item(2))

        let cache = LoomMediaCache<Int, Int>(capacity: 3)
        for id in 1...3 { cache.store(id, for: id) }
        cache.store(4, for: 2)
        XCTAssertNil(cache.remove(2, if: { $0 == 2 }))
        XCTAssertEqual([cache.remove(3), cache.remove(2), cache.remove(1), cache.remove(1)], [3, 4, 1, nil])
        for id in 5...8 { cache.store(id, for: id) }
        XCTAssertNil(cache.item(5))
        XCTAssertEqual([cache.remove(6), cache.remove(7), cache.remove(8)], [6, 7, 8])

        let p = LoomMediaCache<Int, Int>(capacity: 2)
        p.store(1, for: 1); p.store(2, for: 2)
        XCTAssertEqual(p.peek(1), 1)
        p.store(3, for: 3)
        XCTAssertTrue(p.peek(1) == nil && p.peek(2) == 2)

        let rec = LoomMediaCache<Int, Int>(capacity: 2)
        for i in 0..<2 { rec.store(i, for: i) }
        for i in 0..<131072 { _ = rec.item(i % 2) }
        rec.store(2, for: 2)
        XCTAssertNil(rec.item(0))
        rec.store(4, for: 1); rec.store(5, for: 3)
        XCTAssertTrue(rec.item(1) == 4 && rec.item(2) == nil)
        let disabled = LoomMediaCache<Int, Int>(capacity: 0)
        disabled.store(1, for: 1)
        XCTAssertNil(disabled.item(1))
    }

    func testBatchDeduplicationResetAndSingleSubscriberCancellation() {
        let media = LoomMediaBatch<Int, Int, String>(capacity: 2)
        var reply: (([Int: String]) -> Void)?, cancelled = false
        let started = expectation(description: "started")
        media.load = { groups, receive in XCTAssertEqual(groups, [4: [2, 3]]); reply = receive; started.fulfill(); return { cancelled = true } }
        media.prefetch(2, in: 4)
        for key in [2, 3] { _ = media.resolve(key, in: 4) { _ in XCTFail() } }
        wait(for: [started], timeout: 1)
        media.reset()
        XCTAssertTrue(cancelled)
        reply?([2: "late"])
        XCTAssertNil(media.item(2))

        let seen = expectation(description: "delivered"), missed = expectation(description: "missing"), reset = expectation(description: "reset")
        _ = media.resolve(2, in: 3) { XCTAssertNil($0); reset.fulfill() }
        media.reset(completing: true)
        media.load = { _, receive in receive([1: "value"]); return {} }
        let cancel = media.resolve(1, in: 3) { _ in XCTFail() }
        _ = media.resolve(1, in: 3) { XCTAssertEqual($0, "value"); seen.fulfill() }
        _ = media.resolve(2, in: 3) { XCTAssertNil($0); missed.fulfill() }
        cancel?()
        wait(for: [seen, missed, reset], timeout: 1)
        XCTAssertNil(media.resolve(1, in: 3) { XCTAssertEqual($0, "value") })
    }
}

import XCTest
@testable import WalletUI

final class WalletCollectibleArtworkRetentionTests: XCTestCase {
    typealias Retention = WalletCollectibleArtworkRetention<String>

    func testLastSubscriberStartsIdlePeriod() {
        var now: TimeInterval = 0
        let cache = Retention(imageIdleTimeout: 60, entryIdleTimeout: 1800) { now }
        cache.subscribe("a")
        cache.noteImages("a")
        cache.subscribe("a")
        cache.unsubscribe("a")
        now = 2000
        XCTAssertEqual(cache.expire(), .init())
        cache.unsubscribe("a")
        now += 59
        XCTAssertEqual(cache.expire(), .init())
        now += 1
        XCTAssertEqual(cache.expire(), .init(images: ["a"]))
        XCTAssertEqual(cache.expire(), .init())
        XCTAssertFalse(cache.isEmpty)
        now = 3800
        XCTAssertEqual(cache.expire(), .init(entries: ["a"]))
        XCTAssertTrue(cache.isEmpty)
    }

    func testTouchAndNewImagesRefreshOnlyTheirEntry() {
        var now: TimeInterval = 0
        let cache = Retention(imageIdleTimeout: 2, entryIdleTimeout: 5) { now }
        cache.unsubscribe("unknown")
        XCTAssertTrue(cache.isEmpty)
        cache.touch("a")
        cache.noteImages("b")
        now = 2
        XCTAssertEqual(cache.expire(), .init(images: ["b"]))
        cache.touch("a")
        now = 5
        cache.noteImages("b")
        XCTAssertEqual(cache.expire(), .init())
        now = 7
        XCTAssertEqual(cache.expire(), .init(images: ["b"], entries: ["a"]))
    }

    func testEntryExpirySubsumesImageRelease() {
        var now: TimeInterval = 0
        let cache = Retention(imageIdleTimeout: 5, entryIdleTimeout: 1) { now }
        cache.noteImages("a")
        now = 1
        XCTAssertEqual(cache.expire(), .init())
        now = 5
        XCTAssertEqual(cache.expire(), .init(entries: ["a"]))
        XCTAssertTrue(cache.isEmpty)
    }
}

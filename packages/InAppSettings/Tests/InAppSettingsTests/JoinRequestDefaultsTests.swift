@testable import InAppSettings
import TelegramCore
import XCTest

final class JoinRequestDefaultsTests: XCTestCase {
    private let prefs = AccountPreferences(42, store: SettingsTable())

    func testRepeatedDismissedRequestDoesNotReopenTheBanner() {
        let group = EnginePeer.Id(18492352)
        let a = EnginePeer.Id(1), b = EnginePeer.Id(2), c = EnginePeer.Id(3)
        XCTAssertFalse(prefs.canBeShownPendingRequests([], for: group))
        XCTAssertTrue(prefs.canBeShownPendingRequests([a, a], for: group))
        prefs.dismissPendingRequests([a, b, a], for: group)
        XCTAssertFalse(prefs.canBeShownPendingRequests([b, a], for: group))
        XCTAssertFalse(prefs.canBeShownPendingRequests([b, b, a], for: group))
        XCTAssertTrue(prefs.canBeShownPendingRequests([a, a, c], for: group))
    }

    func testDismissalsPreserveFirstSeenOrderAndHandleLargeReplays() {
        let group = EnginePeer.Id(18492353), key = "pendingRequests2_\(group)"
        let page = (1...256).map { EnginePeer.Id(Int64($0)) }
        prefs.store.set([3, 1, 3], for: key)
        let expected = [Int64(3), 1, 2] + (4...256).map(Int64.init)
        prefs.dismissPendingRequests(page + page, for: group)
        XCTAssertEqual(prefs.store.value(key, as: [Int64].self), expected)
        prefs.dismissPendingRequests(Array(page.reversed()), for: group)
        XCTAssertEqual(prefs.store.value(key, as: [Int64].self), expected)
        XCTAssertFalse(prefs.canBeShownPendingRequests(page + page, for: group))
        XCTAssertTrue(prefs.canBeShownPendingRequests(page + [EnginePeer.Id(257)], for: group))
        prefs.store.set([1, 2, 2.5], for: key)
        XCTAssertTrue(prefs.canBeShownPendingRequests([EnginePeer.Id(1)], for: group))
        prefs.store.set(["invalid", "2"], for: key)
        XCTAssertTrue(prefs.canBeShownPendingRequests(page, for: group))
        prefs.dismissPendingRequests([EnginePeer.Id(2)], for: group)
        XCTAssertEqual(prefs.store.value(key, as: [Int64].self), [2])
    }

    #if canImport(Darwin)
    func testRepeatedPageChecksReleaseTemporaryStorage() {
        let group = EnginePeer.Id(18492354), key = "pendingRequests2_\(group)"
        let page = (1...256).map { EnginePeer.Id(Int64($0)) }
        prefs.store.set(page.map { $0.toInt64() }, for: key)
        func check(_ count: Int) -> Int {
            var visible = 0
            for _ in 0..<count {
                autoreleasepool {
                    if prefs.canBeShownPendingRequests(page, for: group) {
                        visible += 1
                    }
                }
            }
            return visible
        }
        XCTAssertEqual(check(128), 0)
        var before = malloc_statistics_t()
        var after = malloc_statistics_t()
        malloc_zone_statistics(nil, &before)
        let visible = check(128)
        malloc_zone_statistics(nil, &after)
        XCTAssertEqual(visible, 0)
        XCTAssertLessThan(Int(after.blocks_in_use) - Int(before.blocks_in_use), 64)
        XCTAssertLessThan(Int(after.size_in_use) - Int(before.size_in_use), 64 * 1024)
    }
    #endif
}

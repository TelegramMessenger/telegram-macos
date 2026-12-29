import Foundation
import InAppSettings
import TelegramCore
import XCTest

final class JoinRequestDefaultsTests: XCTestCase {
    private let account = EnginePeer.Id(7)

    private func withGroup(_ id: EnginePeer.Id, _ body: (EnginePeer.Id, UserDefaults, String) -> Void) {
        let key = "pendingRequests2_\(id)_\(account.toInt64())"
        let defaults = UserDefaults.standard
        let old = defaults.object(forKey: key)
        defer { defaults.set(old, forKey: key) }
        defaults.removeObject(forKey: key)
        body(id, defaults, key)
    }

    func testRepeatedDismissedRequestDoesNotReopenTheBanner() {
        withGroup(EnginePeer.Id(18492352)) { group, _, _ in
            let a = EnginePeer.Id(1)
            let b = EnginePeer.Id(2)
            let c = EnginePeer.Id(3)
            XCTAssertFalse(FastSettings.canBeShownPendingRequests([], for: group, account: account))
            XCTAssertTrue(FastSettings.canBeShownPendingRequests([a, a], for: group, account: account))
            FastSettings.dismissPendingRequests([a, b, a], for: group, account: account)
            XCTAssertFalse(FastSettings.canBeShownPendingRequests([b, a], for: group, account: account))
            XCTAssertFalse(FastSettings.canBeShownPendingRequests([b, b, a], for: group, account: account))
            XCTAssertTrue(FastSettings.canBeShownPendingRequests([a, a, c], for: group, account: account))
        }
    }

    func testDismissalsPreserveFirstSeenOrderAndHandleLargeReplays() {
        withGroup(EnginePeer.Id(18492353)) { group, defaults, key in
            let page = (1...256).map { EnginePeer.Id(Int64($0)) }
            defaults.set([3, 1, 3], forKey: key)
            let expected = [Int64(3), 1, 2] + (4...256).map(Int64.init)
            FastSettings.dismissPendingRequests(page + page, for: group, account: account)
            XCTAssertEqual(defaults.array(forKey: key)?.compactMap { ($0 as? NSNumber)?.int64Value }, expected)
            FastSettings.dismissPendingRequests(Array(page.reversed()), for: group, account: account)
            XCTAssertEqual(defaults.array(forKey: key)?.compactMap { ($0 as? NSNumber)?.int64Value }, expected)
            XCTAssertFalse(FastSettings.canBeShownPendingRequests(page + page, for: group, account: account))
            XCTAssertTrue(FastSettings.canBeShownPendingRequests(page + [EnginePeer.Id(257)], for: group, account: account))
            defaults.set([1, 2, 2.5], forKey: key)
            XCTAssertTrue(FastSettings.canBeShownPendingRequests([EnginePeer.Id(1)], for: group, account: account))
            defaults.set(["invalid", "2"], forKey: key)
            XCTAssertTrue(FastSettings.canBeShownPendingRequests(page, for: group, account: account))
            FastSettings.dismissPendingRequests([EnginePeer.Id(2)], for: group, account: account)
            XCTAssertEqual(defaults.array(forKey: key)?.compactMap { ($0 as? NSNumber)?.int64Value }, [2])
        }
    }

    #if canImport(Darwin)
    func testRepeatedPageChecksReleaseTemporaryStorage() {
        withGroup(EnginePeer.Id(18492354)) { group, defaults, key in
            let page = (1...256).map { EnginePeer.Id(Int64($0)) }
            defaults.set(page.map { $0.toInt64() }, forKey: key)
            func check(_ count: Int) -> Int {
                var visible = 0
                for _ in 0..<count {
                    autoreleasepool {
                        if FastSettings.canBeShownPendingRequests(page, for: group, account: account) {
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
    }
    #endif
}

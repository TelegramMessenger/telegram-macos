import ChatDrawnRules
import Foundation
import PlatformServices
import XCTest

final class ChatDrawnRulesTests: XCTestCase {
    func testCacheReusesValuesSkipsNilAndEvictsAtLimit() {
        let cache = MemoryCache<String, Int>(maximumCount: 2)
        var calls = 0
        XCTAssertEqual(cache.value("a") { calls += 1; return 10 }, 10)
        XCTAssertEqual(cache.value("a") { calls += 1; return 99 }, 10)
        XCTAssertEqual(calls, 1)

        XCTAssertNil(cache.value("missing") { calls += 1; return nil })
        XCTAssertEqual(cache.value("missing") { calls += 1; return 20 }, 20)
        XCTAssertEqual(calls, 3)

        XCTAssertEqual(cache.value("b") { calls += 1; return 30 }, 30)
        XCTAssertEqual(cache.value("a") { calls += 1; return 11 }, 11)
        XCTAssertEqual(calls, 5)
    }

    func testAFullCacheKeepsThePartsInUse() {
        let cache = MemoryCache<Int, Int>(maximumCount: 32)
        var drawn: [Int: Int] = [:]
        for message in 0 ..< 200 {
            for part in Array(-8 ..< 0) + [message] { XCTAssertEqual(cache.value(part) { drawn[part, default: 0] += 1; return part }, part) }
        }
        XCTAssertEqual(drawn.count, 208)
        XCTAssertEqual(drawn.filter { $0.value > 1 }.map(\.key).sorted(), [])
        XCTAssertEqual(cache.count, 32)
    }
}

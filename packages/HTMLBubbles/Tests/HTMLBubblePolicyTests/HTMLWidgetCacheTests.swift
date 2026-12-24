import Foundation
import HTMLBubblePolicy
import XCTest

final class HTMLWidgetCacheTests: XCTestCase {
    private var cache = HTMLWidgetCache<String, Int, String>(capacity: 3)

    private func fill() {
        for (index, key) in ["a", "b", "c"].enumerated() {
            XCTAssertEqual(cache.insert("\(key)1", key, index), [])
        }
    }

    private var keys: [String] { cache.newestFirst.map { $0.key } }

    func testTheOldestWidgetLeavesFirst() {
        fill()
        XCTAssertEqual(keys, ["c", "b", "a"])
        XCTAssertEqual(cache.insert("d1", "d", 3), ["a1"])
        XCTAssertNil(cache.use("a", 0))
        XCTAssertEqual(cache.newestFirst.map { $0.state }, ["d1", "c1", "b1"])
    }

    func testACacheWithoutRoomKeepsNothing() {
        for capacity in [0, -1] {
            var empty = HTMLWidgetCache<String, Int, String>(capacity: capacity)
            XCTAssertEqual(empty.insert("a1", "a", 0), ["a1"])
            XCTAssertNil(empty.use("a", 0))
        }
    }

    func testAWidgetInUseStaysLonger() {
        fill()
        XCTAssertEqual(cache.use("a", 0), "a1")
        XCTAssertEqual(keys, ["a", "c", "b"])
        XCTAssertEqual(cache.insert("d1", "d", 3), ["b1"])
    }

    func testAChangedWidgetIsNotReusedAndGivesUpItsPlace() {
        fill()
        XCTAssertNil(cache.use("a", 9))
        XCTAssertNil(cache.use("d", 0))
        XCTAssertEqual(keys, ["c", "b", "a"])
        XCTAssertEqual(cache.insert("a2", "a", 9), ["a1"])
        XCTAssertEqual(keys, ["a", "c", "b"])
        XCTAssertEqual(cache.use("a", 9), "a2")
        XCTAssertNil(cache.use("a", 0))
    }

    func testAWidgetIsTheSameOnlyWithTheSameContextSizePayloadAndRights() {
        func widget(context: String? = "x", width: Int32 = 1, height: Int32 = 2, payload: [UInt8] = [3], isCopy: Bool = false, canQuery: Bool = false, backgroundQuery: Bool = false, widgetId: Int64? = 4) -> HTMLWidgetIdentity<String> {
            HTMLWidgetIdentity(context: context, width: width, height: height, payload: Data(payload), isCopy: isCopy, canQuery: canQuery, backgroundQuery: backgroundQuery, widgetId: widgetId)
        }
        XCTAssertEqual(widget(), widget())
        let changed = [widget(context: "y"), widget(context: nil), widget(width: 2), widget(height: 1), widget(payload: [4]), widget(isCopy: true), widget(canQuery: true), widget(backgroundQuery: true), widget(widgetId: 5), widget(widgetId: nil)]
        for (index, other) in changed.enumerated() {
            XCTAssertNotEqual(widget(), other, "\(index)")
        }
        XCTAssertEqual(HTMLWidgetIdentity(context: "x", payload: Data(), canQuery: true, backgroundQuery: false), widget(width: 0, height: 0, payload: [], canQuery: true, widgetId: nil))
    }
}

import XCTest
@testable import HTMLBubblePolicy

final class HTMLBubbleHeightsTests: XCTestCase {
    func testAnUnmeasuredBubbleUsesTheHintOrTheWebPageHeight() {
        let heights = HTMLBubbleHeights()
        XCTAssertNil(heights.height(width: 320))
        XCTAssertEqual(heights.expected(width: 320, hint: 0, webKit: false), 0)
        XCTAssertEqual(heights.expected(width: 320, hint: -5, webKit: false), 0)
        XCTAssertEqual(heights.expected(width: 320, hint: 140, webKit: false), 140)
        XCTAssertEqual(heights.expected(width: 320, hint: 140, webKit: true), 320)
        XCTAssertEqual(heights.expected(width: 320, hint: 500, webKit: true), 500)
    }

    func testAPreparedHeightIsNewOnceForEachWidthAndTheme() {
        var heights = HTMLBubbleHeights()
        XCTAssertEqual(heights.prepare(0, key: "320|dark"), .none)
        XCTAssertEqual(heights.prepare(-4, key: "320|dark"), .none)
        XCTAssertFalse(heights.isKnown("320|dark"))
        XCTAssertEqual(heights.prepare(120, key: "320|dark"), .first)
        XCTAssertTrue(heights.isKnown("320|dark"))
        XCTAssertFalse(heights.isKnown("320|light"))
        XCTAssertEqual(heights.prepare(120, key: "320|dark"), .none)
        XCTAssertEqual(heights.prepare(120.25, key: "320|dark"), .changed)
        XCTAssertEqual(heights.height(width: 320), 120.25)
        XCTAssertEqual(heights.prepare(90, key: "240|dark"), .first)
        XCTAssertEqual(heights.height(width: 240.5), 90)
        XCTAssertEqual(heights.height(width: 320.9), 120.25)
    }

    func testAnUnknownWidthTakesTheFirstMeasuredHeightUntilTheBubbleIsShown() {
        var heights = HTMLBubbleHeights()
        heights.prepare(120, key: "320|dark")
        heights.prepare(90, key: "240|dark")
        XCTAssertEqual(heights.expected(width: 500, hint: 400, webKit: true), 120)
        XCTAssertEqual(heights.expected(width: 240, hint: 400, webKit: true), 90)
        heights.liveKey = "500|dark"
        XCTAssertTrue(heights.show(75))
        XCTAssertEqual(heights.expected(width: 640, hint: 400, webKit: true), 75)
        XCTAssertEqual(heights.expected(width: 500, hint: 400, webKit: true), 75)
        XCTAssertEqual(heights.expected(width: 240, hint: 400, webKit: true), 90)
    }

    func testANewHeightOfAPreparedWidgetKeepsTheEstimate() {
        var heights = HTMLBubbleHeights()
        heights.prepare(120, key: "320|dark")
        XCTAssertEqual(heights.prepare(130, key: "320|dark"), .changed)
        XCTAssertEqual(heights.expected(width: 320, hint: 0, webKit: false), 130)
        XCTAssertEqual(heights.expected(width: 500, hint: 0, webKit: false), 120)
    }

    func testAHeightBelowOnePointCounts() {
        var prepared = HTMLBubbleHeights()
        XCTAssertEqual(prepared.prepare(0.25, key: "320|dark"), .first)
        XCTAssertEqual(prepared.expected(width: 320, hint: 140, webKit: false), 0.25)
        XCTAssertEqual(prepared.expected(width: 500, hint: 140, webKit: false), 0.25)
        var shown = HTMLBubbleHeights()
        shown.liveKey = "320|dark"
        XCTAssertTrue(shown.show(0.75))
        XCTAssertEqual(shown.height(width: 320), 0.75)
    }

    func testTheShownThemeWinsOverAnotherOneOfTheSameWidth() {
        var heights = HTMLBubbleHeights()
        heights.prepare(100, key: "320|dark")
        heights.prepare(110, key: "320|light")
        heights.liveKey = "320|light"
        XCTAssertEqual(heights.height(width: 320), 110)
        heights.liveKey = "320|dark"
        XCTAssertEqual(heights.height(width: 320), 100)
    }

    func testAShownHeightIsReportedOnlyWhenItMovedEnough() {
        var heights = HTMLBubbleHeights()
        XCTAssertTrue(heights.show(100))
        XCTAssertNil(heights.height(width: 320), "nothing is remembered for a width before the bubble has one")
        heights.liveKey = "320|dark"
        XCTAssertFalse(heights.show(100.5))
        XCTAssertEqual(heights.height(width: 320), 100.5)
        XCTAssertFalse(heights.show(101))
        XCTAssertTrue(heights.show(101.75))
        XCTAssertFalse(heights.show(0))
        XCTAssertFalse(heights.show(-20))
        XCTAssertEqual(heights.height(width: 320), 101.75)
        XCTAssertEqual(heights.expected(width: 500, hint: 0, webKit: false), 101.75)
    }

    func testForgettingKeepsTheLastHeightAsAnEstimate() {
        var heights = HTMLBubbleHeights()
        heights.liveKey = "320|dark"
        XCTAssertTrue(heights.show(100))
        heights.forget()
        XCTAssertNil(heights.height(width: 320))
        XCTAssertFalse(heights.isKnown("320|dark"))
        XCTAssertEqual(heights.expected(width: 320, hint: 400, webKit: true), 100)
        XCTAssertEqual(heights.prepare(130, key: "320|dark"), .first)
        XCTAssertEqual(heights.expected(width: 320, hint: 400, webKit: true), 130)
        XCTAssertEqual(heights.expected(width: 500, hint: 400, webKit: true), 100)
        heights.forget()
        XCTAssertTrue(heights.show(140))
        XCTAssertEqual(heights.height(width: 320), 140, "the shown bubble still knows its width and theme")
    }
}

import InlineResultRules
import TelegramCore
import XCTest

final class InlineResultPagesTests: XCTestCase {
    func testTheNextPageFollowsTheResultsAlreadyShown() {
        let first = testPage([testResult("1"), testResult("2")], next: "2")
        let both = first.withAdditionalCollection(testPage([testResult("3")], next: "3"))
        XCTAssertEqual(first.nextPageOffset, "2")
        XCTAssertEqual(both.results.map(\.id), ["1", "2", "3"])
        XCTAssertEqual(both.nextPageOffset, "3")
    }

    func testTheLastPageAsksForNoMore() {
        let first = testPage([testResult("1")], next: "1")
        XCTAssertNil(first.withAdditionalCollection(testPage([])).nextPageOffset)
        XCTAssertNil(testPage([testResult("1")], next: "").nextPageOffset, "an empty offset would bring the first page again")
    }

    func testOnlyTypingWaits() {
        let delay = { (query: String, previous: (bot: String, query: String)?, isFirst: Bool) in inlineRequestDelay(bot: "gif", query: query, after: previous, isFirst: isFirst) }
        XCTAssertEqual(delay("cat", nil, true), 0.4)
        XCTAssertEqual(delay("cat", ("gif", "ca"), false), 0.4)
        XCTAssertEqual(delay("c", ("gif", ""), false), 0)
        XCTAssertEqual(delay("", ("gif", "c"), false), 0)
        XCTAssertEqual(delay("cat", ("pic", "cat"), false), 0)
        XCTAssertEqual(delay("cat", nil, false), 0, "the text was a mention before")
    }
}

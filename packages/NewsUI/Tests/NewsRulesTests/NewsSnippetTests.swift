import NewsRules
import XCTest

final class NewsSnippetTests: XCTestCase {
    private func snippet(_ text: String, _ query: String) -> String {
        let match = (text as NSString).range(of: query).location
        return (text as NSString).substring(from: newsSnippetStart(in: text, before: match))
    }

    func testTheSnippetStartsAtAWholeWordAtLeastTwelveUnitsBeforeTheMatch() {
        XCTAssertEqual(snippet("The quick brown fox jumps over the lazy dog", "lazy"), "jumps over the lazy dog")
        XCTAssertEqual(snippet("Быстрая коричневая лиса прыгает через ленивую собаку", "ленивую"), "прыгает через ленивую собаку")
        XCTAssertEqual(snippet("one two", "two"), "one two")
    }

    func testAContractionAndAnAddressStayWhole() {
        XCTAssertEqual(snippet("They said they won't open telegram.org today", "today"), "telegram.org today")
        XCTAssertEqual(snippet("I really think it doesn't matter much", "much"), "doesn't matter much")
    }

    func testIdeographsAreCutOneByOne() {
        XCTAssertEqual(snippet("天地玄黄宇宙洪荒日月盈昃辰宿列张", "张"), "玄黄宇宙洪荒日月盈昃辰宿列张")
    }
}

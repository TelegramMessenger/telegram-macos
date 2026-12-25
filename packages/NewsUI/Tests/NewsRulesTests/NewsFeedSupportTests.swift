import XCTest
import NewsRules

final class NewsFeedSupportTests: XCTestCase {
    func testWeakEntriesSurviveSweepsOnlyWhileOwned() {
        final class Entry {}
        let cache = NewsWeakCache<Entry>()
        var owner: Entry? = Entry()
        weak var observed = owner
        cache["post"] = owner
        for index in 0..<200 {
            let transient = Entry()
            cache[String(index)] = transient
            XCTAssertTrue(cache[String(index)] === transient)
        }
        XCTAssertTrue(cache["post"] === owner)
        owner = nil
        XCTAssertNil(observed)
        XCTAssertNil(cache["post"])
        let replacement = Entry()
        cache["post"] = replacement
        XCTAssertTrue(cache["post"] === replacement)
    }
}

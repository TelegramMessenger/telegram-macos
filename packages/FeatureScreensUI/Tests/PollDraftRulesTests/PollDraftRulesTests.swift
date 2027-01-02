import XCTest
import PollDraftRules

final class PollDraftRulesTests: XCTestCase {
    func testPreparedOptionKeepsOriginalIndexIncludingAfterAnEmptySlot() {
        XCTAssertNil(PollDraftOptionRules.optionIdentifier(forPreparedText: "", index: 1))
        XCTAssertEqual(PollDraftOptionRules.optionIdentifier(forPreparedText: "Third", index: 2), Data("2".utf8))
    }
}

import XCTest
import PollDraftRules

final class PollDraftRulesTests: XCTestCase {
    func testPreparedOptionKeepsOriginalIndexIncludingAfterAnEmptySlot() {
        XCTAssertNil(PollDraftOptionRules.optionIdentifier(forPreparedText: "", index: 1))
        XCTAssertEqual(PollDraftOptionRules.optionIdentifier(forPreparedText: "Third", index: 2), Data("2".utf8))
    }

    func testEditorModesAndEligibilityForOpenAnswers() {
        let editorModes: [String?] = [nil, "newMode", "multiple", "quiz"]
        for anonymous in [false, true] {
            let modes = editorModes.map { NewPollMode(editorMode: $0, anonymous: anonymous) }
            XCTAssertEqual(modes, [.normal(anonymous: anonymous), .normal(anonymous: anonymous), .multiple(anonymous: anonymous), .quiz(anonymous: anonymous)])
            XCTAssertEqual(modes.map(\.isQuiz), [false, false, false, true])
            XCTAssertEqual(modes.map { $0.allowsAddingOptions(requested: true) }, Array(repeating: !anonymous, count: modes.count))
            XCTAssertFalse(modes.contains { $0.allowsAddingOptions(requested: false) })
        }
    }
}

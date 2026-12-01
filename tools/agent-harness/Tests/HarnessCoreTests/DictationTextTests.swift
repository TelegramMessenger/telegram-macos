import XCTest
@testable import HarnessCore

final class DictationTextTests: XCTestCase {
    func testJoinsContiguousDictationWithSentenceAwareSpacing() {
        XCTAssertEqual(DictationText.join(previous: "Because if I don't do that,", next: "And if you see it."), " and if you see it.")
        XCTAssertEqual(DictationText.join(previous: "And if you see it.", next: "well, that works."), " Well, that works.")
        XCTAssertEqual(DictationText.join(previous: "Already spaced. ", next: "Next sentence."), "Next sentence.")
        XCTAssertEqual(DictationText.join(previous: "Hello", next: ", world."), ", world.")
        XCTAssertEqual(DictationText.join(previous: "He said \"stop.\"", next: "then left."), " Then left.")
        XCTAssertEqual(DictationText.join(previous: "Look (", next: "Here."), "Here.")
    }

    func testSmartSpacingAddsASpaceOnlyWhereOneBelongs() {
        for previous: Character in ["a", "Z", "7", ".", "?", ")", "”"] {
            XCTAssertTrue(DictationText.needsLeadingSpace(previous: previous, text: "in progress"), String(previous))
        }
        for previous: Character in ["@", "$", "#", "/", "-", "(", "“", " ", "\n", "\t"] {
            XCTAssertFalse(DictationText.needsLeadingSpace(previous: previous, text: "in progress"), String(previous))
        }
        XCTAssertFalse(DictationText.needsLeadingSpace(previous: "a", text: ""))
        XCTAssertFalse(DictationText.needsLeadingSpace(previous: "a", text: " already spaced"))
        XCTAssertFalse(DictationText.needsLeadingSpace(previous: "a", text: ", then more"))
    }

    func testPreservesLikelyProperNounsMidSentence() {
        XCTAssertEqual(DictationText.join(previous: "Open", next: "GitHub next."), " GitHub next.")
        XCTAssertEqual(DictationText.join(previous: "Message", next: "Slack now."), " Slack now.")
    }

    func testInitialCaseSkipsLeadingPunctuationAndKeepsTheRest() {
        XCTAssertEqual(DictationText.setInitialCase("\"so it goes", uppercase: true), "\"So it goes")
        XCTAssertEqual(DictationText.setInitialCase("The end", uppercase: false), "the end")
        XCTAssertEqual(DictationText.setInitialCase("Theory", uppercase: false), "Theory")
        XCTAssertEqual(DictationText.setInitialCase("123", uppercase: true), "123")
        XCTAssertEqual(DictationText.clean("  Hello there.\n"), "Hello there.")
    }
}

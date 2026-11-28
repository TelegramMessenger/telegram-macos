import XCTest
@testable import HarnessCore

final class DictationShownTextTests: XCTestCase {
    func testAFinalThatDropsTheLastShownWordsGetsThemBack() {
        let rescue = DictationShownText.rescue(final: "Let's move the meeting on Thursday afternoon", shown: "Let's move the meeting on Thursday afternoon at three")
        XCTAssertEqual(rescue?.text, "Let's move the meeting on Thursday afternoon at three")
        XCTAssertEqual(DictationShownText.rescue(final: "Hands-free dictation without holding the", shown: "Hands-free dictation without holding the key")?.text, "Hands-free dictation without holding the key")
    }

    func testTheFinalKeepsItsCorrectionsWhenOnlyTheTailIsAdded() {
        let rescue = DictationShownText.rescue(final: "Let's move the meeting to Thursday afternoon", shown: "let's move the meeting on Thursday afternoon at three")
        XCTAssertEqual(rescue?.text, "Let's move the meeting to Thursday afternoon at three")
    }

    func testAFinalAsLongAsTheShownTextStays() {
        XCTAssertNil(DictationShownText.rescue(final: "Please book a table for four", shown: "Please book a table for four"))
        XCTAssertNil(DictationShownText.rescue(final: "Please book a table for four people", shown: "Please book a table for four"))
        XCTAssertNil(DictationShownText.rescue(final: "Please book a table for for", shown: "Please book a table for four"))
    }

    func testOneChangedLastWordIsTheFinalsCall() {
        XCTAssertNil(DictationShownText.rescue(final: "Don't forget to water the plants", shown: "Don't forget to water the plans today"))
    }

    func testAFinalThatLostMostOfTheWordsFallsBackToTheShownText() {
        XCTAssertEqual(DictationShownText.rescue(final: "Tomorrow", shown: "Starts tomorrow at ten")?.text, "Starts tomorrow at ten")
        XCTAssertEqual(DictationShownText.rescue(final: "", shown: "Starts tomorrow at ten")?.text, "Starts tomorrow at ten")
    }

    func testRussianTailsAreKeptToo() {
        XCTAssertEqual(DictationShownText.rescue(final: "Завтра будет солнечно", shown: "Завтра будет солнечно и тепло")?.text, "Завтра будет солнечно и тепло")
    }
}

import XCTest
@testable import AssistantRules

final class AssistantCallNotesTests: XCTestCase {
    private var notes = AssistantCallNotes(AssistantCallJournal(heading: "Call with Anna", started: Date(timeIntervalSince1970: 0), agent: 7, agentName: "Secretary", parts: []))
    private let words = "We meet on Friday at noon."

    @discardableResult
    private func hear(_ text: String, by speaker: String? = nil, at start: Double = 0, in language: String? = nil) -> Bool {
        let invented: Set<String> = ["you", "Thank you for watching!"]
        return notes.hear(text, in: language, from: speaker, at: start, isInvented: invented.contains)
    }

    private func end(after seconds: Double = 180, failure: String? = nil, isLocked: Bool = false) -> AssistantCallEnding {
        notes.end(after: seconds, failure: failure, date: "Dec 24, 2026", isLocked: isLocked)
    }

    private func prompt(_ ending: AssistantCallEnding, file: StaticString = #filePath, line: UInt = #line) -> [String] {
        guard case let .ask(prompt, _) = ending else {
            XCTFail("\(ending)", file: file, line: line)
            return []
        }
        return prompt.components(separatedBy: "\n")
    }

    func testSilenceAndInventedLinesAreNotWritten() {
        XCTAssertFalse(hear(""))
        XCTAssertFalse(hear(" \n"))
        XCTAssertFalse(hear("you\n"))
        XCTAssertTrue(notes.journal.parts.isEmpty)
        XCTAssertEqual(end(), .say(.nothingHeard(minutes: 3)))
        XCTAssertTrue(hear("Hi."))
    }

    func testThreeLongPiecesDecideTheLanguage() {
        hear(words, in: "en")
        hear(words, in: "de")
        hear(words, in: "en")
        hear(words)
        XCTAssertNil(notes.language)
        hear(words, in: "en")
        XCTAssertEqual(notes.language, "en")
        for _ in 1 ... 4 { hear(words, in: "de") }
        XCTAssertEqual(notes.language, "en")
    }

    func testShortPiecesDoNotDecideTheLanguage() {
        for _ in 1 ... 5 { hear(" \(String(repeating: "a", count: 19)) ", in: "en") }
        XCTAssertNil(notes.language)
        for _ in 1 ... 3 { hear(String(repeating: "a", count: 20), in: "de") }
        XCTAssertEqual(notes.language, "de")
    }

    func testLinesWhisperInventsInSilenceDoNotChooseTheLanguageOfTheCall() {
        for _ in 1 ... 5 { hear("Thank you for watching!", in: "en") }
        XCTAssertNil(notes.language)
        for _ in 1 ... 3 { hear("Wir treffen uns am Freitag.", in: "de") }
        XCTAssertEqual(notes.language, "de")
        XCTAssertEqual(notes.journal.parts.count, 3)
    }

    func testARealThankYouIsWrittenAndVotes() {
        for _ in 1 ... 3 { hear("Thank you, see you tomorrow.", in: "en") }
        XCTAssertEqual(notes.language, "en")
        hear("Thank you.")
        XCTAssertEqual(notes.journal.parts.count, 4)
    }

    func testTheAgentIsAskedForTheNotesOfACall() {
        hear("Friday at noon.", by: "Anna", at: 12)
        XCTAssertEqual(end(after: 200), .ask(prompt(end(after: 200)).joined(separator: "\n"), saying: .writing(minutes: 3)))
        let lines = prompt(end(after: 200))
        XCTAssertEqual(lines.prefix(4), ["[Call transcript · Call with Anna · Dec 24, 2026 · 3 min]", "[00:12] Anna: Friday at noon.", "[End of transcript]", ""])
        XCTAssertEqual(lines.count, 5)
        XCTAssertFalse(lines[4].contains("Telegram quit"))
        XCTAssertTrue(lines[4].contains("instead of translating the garble. Write the call notes now, "))
        XCTAssertTrue(lines[4].hasSuffix("Keep the transcript for follow-up questions."))
    }

    func testTheLengthOfACallIsRoundedAndNeverZero() {
        let lengths: [(Double, Int)] = [(-5, 1), (0, 1), (89, 1), (90, 2), (149, 2), (3600, 60)]
        for (seconds, minutes) in lengths {
            XCTAssertEqual(end(after: seconds), .say(.nothingHeard(minutes: minutes)), "\(seconds)")
        }
    }

    func testAFailureIsToldWhenNothingWasTranscribed() {
        XCTAssertEqual(end(failure: "Dictator is offline"), .say(.notTranscribed("Dictator is offline", minutes: 3)))
        hear(words)
        XCTAssertEqual(end(failure: "Dictator is offline"), end())
    }

    func testACallThatEndsWhileTelegramIsLockedWaits() {
        XCTAssertEqual(end(isLocked: true), .wait)
        hear(words)
        XCTAssertEqual(end(failure: "Dictator is offline", isLocked: true), .wait)
        XCTAssertNotEqual(end(), .wait)
    }

    func testTheAgentHearsThatAnInterruptedCallStopsEarly() {
        XCTAssertEqual(notes.journal.cutOff(date: "today"), .say(.cutOffUnheard))
        hear(words, at: 60)
        let ending = notes.journal.cutOff(date: "today")
        XCTAssertEqual(ending, .ask(prompt(ending).joined(separator: "\n"), saying: .cutOff))
        XCTAssertEqual(prompt(ending).first, "[Call transcript · Call with Anna · today · 2 min]")
        XCTAssertTrue(prompt(ending)[4].contains("the garble. Telegram quit before the call ended, so the transcript stops early; say so in the notes. Write the call notes now"))
    }

    func testNotesOfARemovedAgentBelongToNoAgent() {
        XCTAssertFalse(notes.agentRemoved(8))
        XCTAssertEqual(notes.journal.agent, 7)
        XCTAssertTrue(notes.agentRemoved(7))
        XCTAssertNil(notes.journal.agent)
        hear(words)
        XCTAssertNotEqual(end(), .wait)
        XCTAssertEqual(notes.journal.agentName, "Secretary")
    }

    func testACallBeginsWhenTheRecorderHasStarted() {
        notes.begin(at: Date(timeIntervalSince1970: 5))
        XCTAssertEqual(notes.journal.started, Date(timeIntervalSince1970: 5))
    }
}

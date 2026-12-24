import XCTest
@testable import AssistantRules

final class AssistantGroupAnswerTests: XCTestCase {
    private var chat = Chat("Who goes?")
    private lazy var answer = AssistantGroupAnswer(started: 100, in: chat)

    private func start(_ agent: Int, round: Int? = nil, summary: Bool = false) {
        chat.apply(answer.start(AssistantSpeaker(agent: agent, round: round, summary: summary), in: chat))
    }

    private func write(_ words: String, by agent: Int) {
        chat.apply(answer.write(words, by: agent, in: chat))
    }

    private func reply(_ text: String, by agent: Int, round: Int? = nil, summary: Bool = false) {
        chat.apply(answer.reply(text, by: AssistantSpeaker(agent: agent, round: round, summary: summary), in: chat))
    }

    func testAgentsWriteAtTheSameTimeEachInAnOwnBubble() {
        start(1)
        start(2)
        write("I ", by: 2)
        write("Me", by: 1)
        write("do", by: 2)
        XCTAssertEqual(chat.lines, ["> Who goes?", "Me… @1", "I do… @2"])
        reply(" I do. ", by: 2)
        reply("Me.", by: 1)
        XCTAssertEqual(chat.lines, ["> Who goes?", "Me. @1", "I do. @2"])
        XCTAssertEqual(answer.replies, ["I do.", "Me."])
        XCTAssertEqual(answer.finish(), [])
        XCTAssertTrue(answer.isOver)
        XCTAssertEqual(answer.asked, 1)
    }

    func testARoundAndASummaryHaveTheirOwnBubbles() {
        start(1, round: 1)
        write("First", by: 1)
        start(1, round: 2)
        write("Second", by: 1)
        start(1, round: 2, summary: true)
        write("All", by: 1)
        reply("First.", by: 1, round: 1)
        write(" of it", by: 1)
        XCTAssertEqual(chat.lines.last, "All of it… @1 round 2 summary")
        reply("All.", by: 1, round: 2, summary: true)
        reply("Second.", by: 1, round: 2)
        XCTAssertEqual(chat.lines, ["> Who goes?", "First. @1 round 1", "Second. @1 round 2", "All. @1 round 2 summary"])
    }

    func testAReplyClosesTheOpenBubbleOfItsAgent() {
        write("Me", by: 1)
        reply("Me.", by: 1, round: 3)
        XCTAssertEqual(chat.lines, ["> Who goes?", "Me. @1 round 3"])
        write("More", by: 1)
        XCTAssertEqual(chat.lines, ["> Who goes?", "Me. @1 round 3", "More… @1"])
    }

    func testAnUnannouncedReplyGetsItsOwnRecord() {
        reply("Me.", by: 1, round: 1)
        reply(" \n", by: 2)
        XCTAssertEqual(chat.lines, ["> Who goes?", "Me. @1 round 1"])
        XCTAssertEqual(answer.replies, ["Me."])
    }

    func testAnAgentWithNothingToSayLeavesNoBubble() {
        start(1, round: 1)
        start(2)
        write("Hm", by: 1)
        chat.apply(answer.pass(AssistantSpeaker(agent: 1)))
        XCTAssertEqual(chat.lines, ["> Who goes?", "… @2"])
        chat.apply(answer.pass(AssistantSpeaker(agent: 3)))
        reply("", by: 2)
        XCTAssertEqual(chat.lines, ["> Who goes?"])
        XCTAssertTrue(answer.replies.isEmpty)
    }

    func testAFailureKeepsTheWordsOfItsAgentOnly() {
        write(" Me ", by: 1)
        write("I", by: 2)
        chat.apply(answer.fail(1, error: "busy"))
        chat.apply(answer.fail(3, error: "away"))
        XCTAssertEqual(chat.lines, ["> Who goes?", "Me @1", "I… @2", "! busy @1", "! away @3"])
    }

    func testOneAgentStopsAndTheOthersGoOn() {
        write("Me", by: 1)
        write("I", by: 2)
        chat.apply(answer.stop(1, in: chat, now: 105))
        XCTAssertEqual(answer.stop(1, in: chat, now: 106), [])
        write(" do", by: 2)
        XCTAssertEqual(chat.lines, ["> Who goes?", "Me @1", "I do… @2", "[stopped 100-105] @1"])
        XCTAssertFalse(answer.isOver)
    }

    func testStoppingAllKeepsWhatWasWritten() {
        start(3)
        write("Me ", by: 1)
        write("I", by: 2)
        let edits = answer.stop(in: chat, now: 107)
        XCTAssertEqual(edits.dropLast(), [.remove(2), .closeBubble(3, text: "Me"), .closeBubble(4, text: "I")])
        chat.apply(edits)
        XCTAssertEqual(chat.lines, ["> Who goes?", "Me @1", "I @2", "[stopped 100-107]"])
        XCTAssertTrue(answer.isOver)
        XCTAssertEqual(answer.finish(), [])
    }
}

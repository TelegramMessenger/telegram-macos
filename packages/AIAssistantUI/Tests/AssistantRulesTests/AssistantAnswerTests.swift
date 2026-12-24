import XCTest
@testable import AssistantRules

final class AssistantAnswerTests: XCTestCase {
    private var chat = Chat("Weather?")
    private var answer = AssistantAnswer(started: 100)

    private func begin(_ next: AssistantAnswer = AssistantAnswer(started: 100), placeholder: Int32? = nil) {
        answer = next
        chat.apply(answer.begin(in: chat, placeholder: placeholder))
    }

    private func write(_ words: String...) {
        for word in words { chat.apply(answer.write(word, in: chat)) }
    }

    private func show(_ steps: String) {
        chat.apply(answer.show(steps, in: chat))
    }

    func testWordsGrowInOneBubbleUntilTheReplyIsThere() {
        begin()
        XCTAssertEqual(chat.lines, ["> Weather?", "…"])
        write("It ", "rains")
        chat.apply(answer.join("t1"))
        XCTAssertEqual(chat.lines, ["> Weather?", "It rains… #t1"])
        XCTAssertFalse(answer.isOver)
        chat.apply(answer.finish("  It rains.\n", steps: nil, in: chat))
        XCTAssertEqual(chat.lines, ["> Weather?", "It rains. (to 1) #t1"])
        XCTAssertTrue(answer.isOver)
    }

    func testTheFirstStepsTakeTheEmptyBubble() {
        begin()
        write(" \n")
        chat.apply(answer.join("t1"))
        show("searching")
        XCTAssertEqual(chat.lines, ["> Weather?", "[searching] #t1"])
        XCTAssertNil(answer.bubble)
        show("reading")
        XCTAssertEqual(chat.lines, ["> Weather?", "[reading] #t1"])
    }

    func testStepsAfterWordsGetTheirOwnCardAndTheRestFollowsAboveIt() {
        begin()
        chat.apply(answer.join("t1"))
        write("Let me look.")
        show("searching")
        XCTAssertEqual(chat.lines, ["> Weather?", "Let me look. #t1", "[searching] #t1"])
        write(" It", " rains")
        XCTAssertEqual(chat.lines, ["> Weather?", "Let me look. #t1", " It rains… #t1", "[searching] #t1"])
        XCTAssertEqual(answer.bubble, 3)
        XCTAssertEqual(answer.card, 4)
        chat.apply(answer.finish("Let me look. It rains.", steps: "searched", in: chat))
        XCTAssertEqual(chat.lines, ["> Weather?", "Let me look. #t1", "It rains. (to 1) #t1", "[searched] #t1"])
    }

    func testWordsBelowALaterMessageGetANewBubble() {
        begin()
        show("searching")
        chat.apply(answer.join("t1"))
        chat.ask("And tomorrow?")
        chat.add(card: "reminder")
        write("Rain")
        XCTAssertEqual(chat.lines, ["> Weather?", "[searching] #t1", "> And tomorrow?", "[reminder]", "Rain… #t1"])
        chat.apply(answer.finish("Rain", steps: "searched", in: chat))
        XCTAssertEqual(chat.lines, ["> Weather?", "[searched] #t1", "> And tomorrow?", "[reminder]", "Rain (to 1) #t1"])
    }

    func testACardWithoutItsContentIsNotMoved() {
        begin()
        show("searching")
        chat.records[1].widget = nil
        write("Rain")
        XCTAssertEqual(chat.lines, ["> Weather?", "", "Rain…"])
    }

    func testAReplyWithoutABubbleGetsItsOwnRecord() {
        begin()
        show("searching")
        chat.apply(answer.finish("Rain", steps: "searched", in: chat))
        XCTAssertEqual(chat.lines, ["> Weather?", "[searched]", "Rain (to 1)"])
    }

    func testOnlyWhatWasNotShownYetIsAddedAtTheEnd() {
        begin()
        write("One. ")
        show("a")
        write("Two. ")
        XCTAssertEqual(answer.finish("Three.", steps: nil, in: chat), [.answer("Three.", in: 3, by: nil, to: 1), .announce])
        begin()
        write("One. ")
        show("a")
        XCTAssertEqual(answer.finish("One. Two.", steps: "b", in: chat), [.updateCard(6, data: "b"), .answer("Two.", in: nil, by: nil, to: 1), .announce])
    }

    func testASilentReplyKeepsItsCardAndNoEmptyBubble() {
        begin()
        chat.apply(answer.finish(" \n", steps: nil, in: chat))
        XCTAssertEqual(chat.lines, ["> Weather?"])
        begin()
        show("sending")
        chat.apply(answer.finish("", steps: "sent", in: chat))
        XCTAssertEqual(chat.lines, ["> Weather?", "[sent, kept]"])
        begin()
        write("Done.")
        show("sending")
        write("")
        chat.apply(answer.finish("Done.", steps: "sent", in: chat))
        XCTAssertEqual(chat.lines.suffix(2), ["Done.", "[sent, kept]"])
    }

    func testStoppingKeepsTheWordsAndNamesTheQuestionToContinue() {
        begin()
        write(" It rains ")
        chat.apply(answer.stop(steps: nil, in: chat, now: 105, continueAfter: 1))
        XCTAssertEqual(chat.lines, ["> Weather?", "It rains", "[stopped 100-105 after 1]"])
        XCTAssertTrue(answer.isOver)
        begin()
        chat.apply(answer.stop(steps: nil, in: chat, now: 101, continueAfter: nil))
        XCTAssertEqual(chat.lines.dropFirst(3), ["[stopped 100-101]"])
        begin()
        show("searching")
        chat.apply(answer.stop(steps: "stopped search", in: chat, now: 101, continueAfter: 1))
        XCTAssertEqual(chat.lines.dropFirst(4), ["[stopped search]"])
    }

    func testAFailureKeepsWhatIsThere() {
        begin()
        write("It ra")
        show("searching")
        write("ins ")
        chat.apply(answer.fail(steps: "failed search", in: chat))
        XCTAssertEqual(chat.lines, ["> Weather?", "It ra", "ins", "[failed search]"])
        begin()
        chat.apply(answer.fail(steps: nil, in: chat))
        XCTAssertEqual(chat.lines.count, 4)
    }

    func testALostConnectionLeavesAnEmptyBubbleForTheSameTurn() {
        begin()
        chat.apply(answer.join("t1"))
        XCTAssertEqual(answer.suspend(in: chat), [.link(2, turn: "t1")])
        XCTAssertEqual(answer.bubble, 2)
        XCTAssertTrue(answer.isOver)
        begin()
        chat.apply(answer.join("t2"))
        write("It ")
        chat.apply(answer.suspend(in: chat))
        XCTAssertEqual(chat.lines.suffix(2), ["It  #t2", "… #t2"])
        begin()
        chat.apply(answer.join("t3"))
        show("searching")
        chat.apply(answer.suspend(in: chat))
        XCTAssertEqual(chat.lines.suffix(2), ["[searching] #t3", "… #t3"])
        XCTAssertEqual(answer.bubble, 6)
        XCTAssertEqual(answer.card, 5)
    }

    func testAResumedTurnGoesOnWhereItWas() {
        let card = chat.add(card: "searching", turn: "t1"), bubble = chat.add(turn: "t1")
        begin(AssistantAnswer(started: 90, turn: "t1", card: card, shown: "Let me look."), placeholder: bubble)
        XCTAssertEqual(chat.lines, ["> Weather?", "[searching] #t1", "… #t1"])
        write(" It rains.")
        chat.apply(answer.finish("Let me look. It rains.", steps: nil, in: chat))
        XCTAssertEqual(chat.lines, ["> Weather?", "[searching, done] #t1", "It rains. (to 1) #t1"])
    }

    func testAResumedTurnWithoutItsBubbleOpensANewOne() {
        begin(AssistantAnswer(started: 90, turn: "t1", card: chat.add(card: "searching")), placeholder: 77)
        XCTAssertEqual(chat.lines, ["> Weather?", "[searching]", "…"])
        chat.apply(answer.fail(steps: nil, in: chat))
        XCTAssertEqual(chat.lines, ["> Weather?", "[searching, failed]"])
        begin(AssistantAnswer(started: 90, turn: "t1", card: chat.add(card: "reading")))
        chat.apply(answer.stop(steps: nil, in: chat, now: 95, continueAfter: 1))
        XCTAssertEqual(chat.lines, ["> Weather?", "[searching, failed]", "[reading, stopped]"])
        begin(AssistantAnswer(started: 90, turn: "t2"), placeholder: 77)
        show("reading")
        XCTAssertEqual(chat.lines.last, "[reading] #t2")
    }

    func testAResumedCardThatMovedIsSettledWhereItIsNow() {
        begin(AssistantAnswer(started: 90, turn: "t1", card: chat.add(card: "searching", turn: "t1")))
        XCTAssertEqual(chat.lines, ["> Weather?", "[searching] #t1"])
        write("Rain")
        XCTAssertEqual(chat.lines, ["> Weather?", "Rain… #t1", "[searching] #t1"])
        chat.apply(answer.finish("Rain", steps: nil, in: chat))
        XCTAssertEqual(chat.lines, ["> Weather?", "Rain (to 1) #t1", "[searching, done] #t1"])
    }

    func testAnAddressedAgentSignsItsCardAndTheRest() {
        begin(AssistantAnswer(started: 100, by: AssistantSpeaker(agent: 7)))
        write("Let me look.")
        show("searching")
        write(" It rains.")
        XCTAssertEqual(chat.lines, ["> Weather?", "Let me look. @7", " It rains.… @7", "[searching] @7"])
        chat.ask("And tomorrow?")
        begin(AssistantAnswer(started: 100, by: AssistantSpeaker(agent: 7)))
        show("searching")
        chat.ask("Or later?")
        write("Rain")
        XCTAssertEqual(chat.lines.suffix(3), ["[searching] @7", "> Or later?", "Rain… @7"])
        begin(AssistantAnswer(started: 100, by: AssistantSpeaker(agent: 7)))
        show("reading")
        chat.apply(answer.finish("Snow", steps: "read", in: chat))
        XCTAssertEqual(chat.lines.suffix(2), ["[read] @7", "Snow (to 7) @7"])
    }

    func testAnAddressedAgentSignsTheRestOfAResumedAnswer() {
        let speaker = AssistantSpeaker(agent: 7)
        begin(AssistantAnswer(started: 100, turn: "t1"), placeholder: chat.add(turn: "t1", by: speaker))
        write("Let me look.")
        show("searching")
        write(" It rains.")
        XCTAssertEqual(chat.lines, ["> Weather?", "Let me look. #t1 @7", " It rains.… #t1 @7", "[searching] #t1 @7"])
        chat.ask("And tomorrow?")
        begin(AssistantAnswer(started: 100, turn: "t2", card: chat.add(card: "searching", turn: "t2", by: speaker)))
        chat.ask("Or later?")
        write("Rain")
        XCTAssertEqual(chat.lines.suffix(3), ["[searching] #t2 @7", "> Or later?", "Rain… #t2 @7"])
        let bubble = chat.add(turn: "t3")
        begin(AssistantAnswer(started: 100, turn: "t3", card: chat.add(card: "sending", turn: "t3", by: speaker)), placeholder: bubble)
        write("Sent.")
        chat.apply(answer.dropCard())
        show("reading")
        XCTAssertEqual(chat.lines.suffix(2), ["Sent. #t3", "[reading] #t3 @7"])
    }

    func testTheStoppedCardOfAResumedAnswerIsSigned() {
        begin(AssistantAnswer(started: 90, turn: "t1"), placeholder: chat.add(turn: "t1", by: AssistantSpeaker(agent: 7)))
        chat.apply(answer.stop(steps: nil, in: chat, now: 95, continueAfter: nil))
        XCTAssertEqual(chat.lines, ["> Weather?", "[stopped 90-95] @7"])
    }

    func testTheStoppedCardOfAnAddressedAgentIsSigned() {
        begin(AssistantAnswer(started: 100, by: AssistantSpeaker(agent: 7)))
        chat.apply(answer.stop(steps: nil, in: chat, now: 103, continueAfter: nil))
        XCTAssertEqual(chat.lines, ["> Weather?", "[stopped 100-103] @7"])
    }

    func testALateStepLeavesTheWordsThatWereRead() {
        begin()
        write("Let me look.")
        chat.apply(answer.stop(steps: nil, in: chat, now: 101, continueAfter: nil))
        show("searching")
        XCTAssertEqual(chat.lines, ["> Weather?", "Let me look.", "[stopped 100-101]"])
        begin()
        chat.apply(answer.finish("It rains.", steps: nil, in: chat))
        show("searching")
        XCTAssertEqual(chat.lines.dropFirst(3), ["It rains. (to 1)"])
    }

    func testALateStepLeavesTheFinishedCard() {
        begin()
        show("searching")
        write("It rains.")
        chat.apply(answer.finish("It rains.", steps: "searched", in: chat))
        show("reading")
        XCTAssertEqual(chat.lines, ["> Weather?", "It rains. (to 1)", "[searched]"])
    }

    func testTheAnswerIsStoredWhenItIsAnnounced() {
        begin()
        chat.apply(answer.finish("It rains.", steps: nil, in: chat))
        begin()
        show("searching")
        chat.apply(answer.finish("It pours.", steps: "searched", in: chat))
        begin()
        chat.apply(answer.finish(" ", steps: nil, in: chat))
        begin()
        write("Done.")
        show("sending")
        chat.apply(answer.finish("Done.", steps: "sent", in: chat))
        XCTAssertEqual(chat.announced, ["It rains. (to 1)", "It pours. (to 1)", "[sent, kept]"])
    }

    func testAStepThatWasHandedOverLeavesNoEmptyCard() {
        begin()
        XCTAssertEqual(answer.dropCard(), [])
        show("sending")
        chat.apply(answer.dropCard())
        XCTAssertEqual(chat.lines, ["> Weather?"])
        write("Sent.")
        XCTAssertEqual(chat.lines, ["> Weather?", "Sent.…"])
        chat.apply(answer.stop(steps: nil, in: chat, now: 101, continueAfter: nil))
        XCTAssertEqual(chat.lines, ["> Weather?", "Sent.", "[stopped 100-101]"])
        begin()
        write("One. ")
        show("sending")
        chat.apply(answer.dropCard())
        show("reading")
        chat.apply(answer.finish("One. Two.", steps: "read", in: chat))
        XCTAssertEqual(chat.lines.suffix(3), ["One. ", "[read]", "Two. (to 1)"])
    }

    func testTheQueueIsLeftOnce() {
        XCTAssertFalse(answer.leaveQueue())
        answer.queue()
        XCTAssertTrue(answer.leaveQueue())
        XCTAssertFalse(answer.leaveQueue())
        answer.abandon()
        XCTAssertTrue(answer.isOver)
    }
}

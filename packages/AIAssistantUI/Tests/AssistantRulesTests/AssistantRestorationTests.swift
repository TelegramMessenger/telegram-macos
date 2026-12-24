import XCTest
@testable import AssistantRules

final class AssistantRestorationTests: XCTestCase {
    private typealias Turn = AssistantRestoration.Turn

    func testNothingUnfinishedChangesNothing() {
        let restoration = AssistantRestoration([])
        XCTAssertEqual(restoration.edits, [])
        XCTAssertEqual(restoration.turns, [])
        XCTAssertTrue(restoration.tasks.isEmpty)
    }

    func testOnlyTheLastEmptyBubbleWithATurnWaitsOn() {
        let restoration = AssistantRestoration([(1, "t1", .words), (3, nil, .words), (4, "t2", .words), (6, nil, .words)])
        XCTAssertEqual(restoration.turns, [Turn(id: "t2", bubble: 4)])
        XCTAssertEqual(restoration.edits, [.write("", in: 4), .remove(1), .remove(3), .remove(6)])
    }

    func testABubbleAndACardOfOneTurnGoOnTogether() {
        let restoration = AssistantRestoration([(2, "t1", .steps(since: 90)), (3, "t1", .words)])
        XCTAssertEqual(restoration.turns, [Turn(id: "t1", bubble: 3, card: 2, started: 90)])
        XCTAssertEqual(restoration.edits, [.write("", in: 3)])
    }

    func testEveryTurnWithACardGoesOn() {
        let restoration = AssistantRestoration([(2, "t1", .steps(since: 90)), (5, "t2", .steps(since: nil)), (7, "t2", .steps(since: 95))])
        XCTAssertEqual(restoration.turns, [Turn(id: "t1", card: 2, started: 90), Turn(id: "t2", card: 7, started: 95)])
        XCTAssertEqual(restoration.edits, [])
    }

    func testStepsWithoutATurnDidNotFinish() {
        let restoration = AssistantRestoration([(2, nil, .steps(since: 90))])
        XCTAssertEqual(restoration.turns, [])
        XCTAssertEqual(restoration.edits, [.settleCard(2, .failed)])
    }

    func testBackgroundTasksAreAskedForAndLeftAlone() {
        let restoration = AssistantRestoration([(2, "t1", .task(8)), (3, nil, .task(9))])
        XCTAssertEqual(restoration.tasks.map(\.record), [2, 3])
        XCTAssertEqual(restoration.tasks.map(\.task), [8, 9])
        XCTAssertEqual(restoration.edits, [])
        XCTAssertEqual(restoration.turns, [])
    }

    func testQuestionsAreAskedAgainOrExpire() {
        let restoration = AssistantRestoration([(2, nil, .question(canAskAgain: true)), (3, nil, .question(canAskAgain: false))])
        XCTAssertEqual(restoration.edits, [.askAgain(2), .expire(3)])
    }

    func testAnUnfinishedCompactionFailsAndAnOldStopBecomesACard() {
        let restoration = AssistantRestoration([(2, nil, .compaction), (3, nil, .stoppedText)])
        XCTAssertEqual(restoration.edits, [.failCompaction(2), .replaceStoppedText(3)])
    }

    func testARestoredTurnEndsInItsOwnRecords() {
        var chat = Chat("Weather?")
        chat.add(turn: "t0")
        let card = chat.add(card: "searching", turn: "t1"), bubble = chat.add(turn: "t1")
        let restoration = AssistantRestoration([(2, "t0", .words), (card, "t1", .steps(since: 90)), (bubble, "t1", .words)])
        chat.apply(restoration.edits)
        XCTAssertEqual(chat.lines, ["> Weather?", "[searching] #t1", "… #t1"])
        for turn in restoration.turns {
            var answer = AssistantAnswer(started: 90, turn: turn.id, card: turn.card)
            chat.apply(answer.begin(in: chat, placeholder: turn.bubble))
            chat.apply(answer.write("It rains", in: chat))
            chat.apply(answer.finish("It rains.", steps: nil, in: chat))
        }
        XCTAssertEqual(chat.lines, ["> Weather?", "[searching, done] #t1", "It rains. (to 1) #t1"])
    }
}

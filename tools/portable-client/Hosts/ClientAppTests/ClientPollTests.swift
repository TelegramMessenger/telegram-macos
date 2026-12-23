@testable import ClientApp
import Foundation
import TelegramCore
import XCTest

final class ClientPollTests: XCTestCase {
    private let first = Data([0]), second = Data([1])

    private func poll(quiz: Int? = nil, multiple: Bool = false, chosen: Set<Int> = [], closed: Bool = false, solution: String? = nil) -> TelegramMediaPoll {
        ClientSample.poll(1, "Question", [("One", 3), ("Two", 6), ("Three", 2)], quiz: quiz, multiple: multiple, chosen: chosen, closed: closed, solution: solution)
    }

    func testResultsStayHiddenUntilTheVote() {
        let open = ClientPoll(poll())
        XCTAssertEqual(open.options.map(\.percent), [nil, nil, nil])
        XCTAssertEqual(open.tap(first), .send([first]))
        XCTAssertFalse(open.needsButton)

        let voted = ClientPoll(poll(chosen: [1]))
        XCTAssertEqual(voted.options.compactMap(\.percent).reduce(0, +), 100)
        XCTAssertEqual(voted.options.map(\.mark), [nil, .chosen, nil])
        XCTAssertEqual(voted.options[1].share, 1)
        XCTAssertEqual(voted.tap(first), .none)
        XCTAssertEqual(ClientPoll(poll(closed: true)).tap(first), .none)
    }

    func testSeveralAnswersAreCollectedThenSent() {
        XCTAssertEqual(ClientPoll(poll(multiple: true)).tap(second), .pick([second]))
        let picked = ClientPoll(poll(multiple: true), vote: ClientVote(picked: [second]))
        XCTAssertTrue(picked.canSend)
        XCTAssertEqual(picked.tap(first), .pick([second, first]))
        XCTAssertEqual(picked.tap(second), .pick([]))
        let sending = ClientPoll(poll(multiple: true), vote: ClientVote(picked: [second], isSending: true))
        XCTAssertFalse(sending.canSend)
        XCTAssertEqual(sending.tap(first), .none)
    }

    func testQuizMarksTheWrongAndTheRightAnswer() {
        XCTAssertNil(ClientPoll(poll(quiz: 1, solution: "Why")).solution)
        let wrong = ClientPoll(poll(quiz: 1, chosen: [0], solution: "Why"))
        XCTAssertEqual(wrong.options.map(\.mark), [.incorrect, .correct, nil])
        XCTAssertEqual(wrong.solution?.text, "Why")
        XCTAssertEqual(ClientPoll(poll(quiz: 1, chosen: [1])).options.map(\.mark), [nil, .correct, nil])
    }

    func testTotals() {
        XCTAssertEqual(ClientPoll(poll()).totalKey, "Chat.Poll.TotalVotes1")
        XCTAssertEqual(ClientPoll(poll(quiz: 0)).totalKey, "Chat.Quiz.TotalVotes")
        XCTAssertEqual(ClientPoll(ClientSample.poll(1, "Question", [("One", 0)])).totalKey, "Chat.Poll.TotalVotesEmpty")
        XCTAssertEqual(ClientPoll(ClientSample.poll(1, "Question", [("One", 0)], closed: true)).totalKey, "Chat.Poll.TotalVotesResultEmpty")
    }
}

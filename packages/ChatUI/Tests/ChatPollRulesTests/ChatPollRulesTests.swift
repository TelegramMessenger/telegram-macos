import ChatPollRules
import Foundation
import TelegramCore
import XCTest

final class ChatPollRulesTests: XCTestCase {
    private func id(_ index: Int) -> Data { Data([UInt8(index)]) }

    private func poll(_ votes: [Int32] = [3, 6, 2], quiz: Set<Int>? = nil, multiple: Bool = false, chosen: Set<Int> = [], isPublic: Bool = false, closed: Bool = false, total: Int32? = 11,
                      hidden: Bool = false, shuffled: Bool = false, open: Bool = false, timeout: Int32? = nil, deadline: Int32? = nil, number: Int64 = 1, solution: String? = nil) -> TelegramMediaPoll {
        let voters = votes.enumerated().map { TelegramMediaPollOptionVoters(selected: chosen.contains($0), opaqueIdentifier: id($0), count: $1, isCorrect: quiz?.contains($0) == true) }
        let results = TelegramMediaPollResults(voters: voters, totalVoters: total, recentVoters: [], solution: solution.map { TelegramMediaPollResults.Solution(text: $0, entities: []) }, hasUnseenVotes: nil, canViewStats: false)
        return TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: number), publicity: isPublic ? .public : .anonymous, kind: quiz == nil ? .poll(multipleAnswers: multiple) : .quiz(multipleAnswers: multiple),
                                 text: "Question", textEntities: [], options: votes.indices.map { TelegramMediaPollOption(text: "Option", entities: [], opaqueIdentifier: id($0), date: nil, addedBy: nil) },
                                 correctAnswers: quiz.map { $0.map(id) }, results: results, isClosed: closed, deadlineTimeout: timeout, deadlineDate: deadline, pollHash: 0, openAnswers: open, revotingDisabled: false,
                                 shuffleAnswers: shuffled, hideResultsUntilClose: hidden, isCreator: false, attachedMedia: nil, restrictToSubscribers: false, countries: [])
    }

    func testResultsAppearWithTheVoteOrTheEnd() {
        let open = ChatPollRules(poll())
        XCTAssertEqual(open.options.map(\.percent), [nil, nil, nil])
        XCTAssertEqual(open.options.map(\.share), [nil, nil, nil])
        for rules in [ChatPollRules(poll(chosen: [1])), ChatPollRules(poll(closed: true))] {
            XCTAssertEqual(rules.options.map(\.percent), [27, 55, 18])
            XCTAssertEqual(rules.options.map(\.share), [Float(27) / 55, 1, Float(18) / 55])
            XCTAssertEqual(rules.options.map(\.voteCount), [3, 6, 2])
        }
        XCTAssertEqual(ChatPollRules(poll(chosen: [1])).options.map(\.mark), [nil, .chosen, nil])
        XCTAssertEqual(ChatPollRules(poll([0, 0], closed: true, total: 0)).options.map(\.share), [0, 0])
        XCTAssertEqual(ChatPollRules(poll(closed: true, total: nil)).options.map(\.percent), [0, 0, 0])
    }

    func testHiddenResultsShowOnlyTheOwnVote() {
        let rules = ChatPollRules(poll(quiz: [0], chosen: [1], isPublic: true, hidden: true))
        XCTAssertTrue(rules.hidesResults)
        XCTAssertEqual(rules.options.map(\.percent), [nil, nil, nil])
        XCTAssertEqual(rules.options.map(\.mark), [nil, .chosen, nil])
        XCTAssertEqual(rules.tap(id(0)), .wait)
        XCTAssertFalse(ChatPollRules(poll(chosen: [1], closed: true, hidden: true)).hidesResults)
    }

    func testAQuizMarksTheWrongAndTheRightAnswer() {
        XCTAssertNil(ChatPollRules(poll(quiz: [1], solution: "Why")).solution)
        let wrong = ChatPollRules(poll(quiz: [1], chosen: [0], solution: "Why"))
        XCTAssertEqual(wrong.options.map(\.mark), [.incorrect, .correct, nil])
        XCTAssertEqual(wrong.solution?.text, "Why")
        XCTAssertEqual(ChatPollRules(poll(quiz: [1], chosen: [1])).options.map(\.mark), [nil, .correct, nil])
        XCTAssertEqual(ChatPollRules(poll(quiz: [1], closed: true, solution: "Why")).solution?.text, "Why")
        XCTAssertNil(ChatPollRules(poll(quiz: [1], chosen: [0])).solution)
        XCTAssertEqual([[1], [0, 1], [0, 1, 2], [2]].map { ChatPollRules(poll(quiz: [0, 1], multiple: true, chosen: $0)).isAnsweredRight }, [false, true, false, false])
    }

    func testOneAnswerIsSentAtOnceAndSeveralAreCollected() {
        let single = ChatPollRules(poll())
        XCTAssertEqual(single.tap(id(0)), .send([id(0)]))
        XCTAssertEqual(single.tap(id(9)), .none)
        let several = ChatPollRules(poll(multiple: true))
        XCTAssertFalse(several.isButtonEnabled)
        XCTAssertEqual(several.tap(id(1)), .pick([id(1)]))
        let picked = ChatPollRules(poll(multiple: true), vote: .init(picked: [id(1)]))
        XCTAssertEqual(picked.options.map(\.isPicked), [false, true, false])
        XCTAssertEqual(picked.tap(id(0)), .pick([id(1), id(0)]))
        XCTAssertEqual(picked.tap(id(1)), .pick([]))
        XCTAssertTrue(picked.isButtonEnabled)
        XCTAssertEqual(picked.button, .send([id(1)]))
        XCTAssertEqual(ChatPollRules(poll(multiple: true), vote: .init(picked: [id(1)], isSending: true)).tap(id(0)), .none)
        let pending = ChatPollRules(poll(multiple: true), vote: .init(picked: [id(1)]), isPending: true)
        XCTAssertEqual(pending.tap(id(0)), .none)
        XCTAssertFalse(pending.isButtonEnabled)
    }

    func testOnlyAPublicPollShowsWhoVoted() {
        let closed = ChatPollRules(poll(multiple: true, isPublic: true, closed: true))
        XCTAssertTrue(closed.isButtonEnabled)
        XCTAssertEqual(closed.button, .results(nil))
        XCTAssertEqual(ChatPollRules(poll(chosen: [1], isPublic: true)).tap(id(0)), .results(id(0)))
        XCTAssertEqual(ChatPollRules(poll(isPublic: true, closed: true)).tap(id(2)), .results(id(2)))
        XCTAssertEqual(ChatPollRules(poll(chosen: [1])).tap(id(0)), .none)
        XCTAssertEqual(ChatPollRules(poll(chosen: [1], isPublic: true)).button, .results(nil))
        XCTAssertEqual(ChatPollRules(poll(chosen: [1], isPublic: true), isBotQuiz: true).button, .none)
        XCTAssertEqual(ChatPollRules(poll([0, 0], isPublic: true, closed: true, total: 0)).button, .none)
    }

    func testTheTimeLeftIsShownUntilTheVoteOrTheResults() {
        for (timeout, deadline) in [(Int32(60), nil), (nil, Int32(160))] {
            XCTAssertTrue(ChatPollRules(poll(timeout: timeout, deadline: deadline)).showsTimeLeft)
            XCTAssertFalse(ChatPollRules(poll(chosen: [0], timeout: timeout, deadline: deadline)).showsTimeLeft)
            XCTAssertTrue(ChatPollRules(poll(chosen: [0], hidden: true, timeout: timeout, deadline: deadline)).showsTimeLeft)
            XCTAssertFalse(ChatPollRules(poll(closed: true, timeout: timeout, deadline: deadline)).showsTimeLeft)
            XCTAssertEqual(ChatPollRules(poll(timeout: timeout, deadline: deadline)).closes(sent: 100), 160)
        }
        for invalid in [Int32.min, 0] {
            XCTAssertFalse(ChatPollRules(poll(deadline: invalid)).showsTimeLeft)
            XCTAssertNil(ChatPollRules(poll(deadline: invalid)).closes(sent: 100))
        }
        XCTAssertFalse(ChatPollRules(poll()).showsTimeLeft)
        XCTAssertEqual(ChatPollRules(poll(timeout: 60, deadline: 200)).closes(sent: 100), 160)
        XCTAssertEqual(ChatPollRules(poll(timeout: 60)).closes(sent: .max), .max)
        XCTAssertNil(ChatPollRules(poll()).closes(sent: 100))
    }

    func testOnlyAnOpenPollTakesOptions() {
        XCTAssertTrue(ChatPollRules(poll(open: true)).takesOptions(limit: 10))
        XCTAssertFalse(ChatPollRules(poll(open: true)).takesOptions(limit: 3))
        XCTAssertFalse(ChatPollRules(poll(closed: true, open: true)).takesOptions(limit: 10))
        XCTAssertFalse(ChatPollRules(poll()).takesOptions(limit: 10))
    }

    func testShuffledOptionsKeepTheirOrderAndVotes() {
        let votes = Array(Int32(1) ... 8), orders = (1 ... 4).map { number in ChatPollRules(poll(votes, chosen: [0], total: 36, shuffled: true, number: number)).options }
        XCTAssertEqual(orders[0].map(\.id), ChatPollRules(poll(votes, shuffled: true, number: 1)).options.map(\.id))
        XCTAssertGreaterThan(Set(orders.map { $0.map(\.id) }).count, 1)
        for options in orders {
            XCTAssertEqual(Set(options.map(\.id)), Set(votes.indices.map(id)))
            XCTAssertTrue(options.allSatisfy { $0.voteCount == Int32($0.id[0]) + 1 })
        }
    }
}

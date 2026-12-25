import XCTest
@testable import AssistantRules

final class AssistantFailureRulesTests: XCTestCase {
    private enum Card: AssistantFailureRules {}

    private struct Failure: AssistantFailure {
        var canContinue: Bool
    }

    private struct Message: AssistantFailureRecord {
        var id: Int32
        var outgoing = false
        var failure: Failure?
    }

    private func command(_ records: [Message], before id: Int32? = nil, canRetry: Set<Int32> = [], ran: Set<Int32> = []) -> AssistantRetryCommand {
        Card.retryCommand(records, before: id, canRetry: canRetry.contains, ran: ran.contains)
    }

    func testAnInterruptedAnswerContinuesAndAFailedOneIsTriedAgain() {
        func action(canContinue: Bool, canRetry: Bool) -> AssistantFailureAction? {
            Card.action(.init(failure: Failure(canContinue: canContinue), canRetry: canRetry, spent: false, running: false))
        }
        XCTAssertEqual(action(canContinue: true, canRetry: true), .resume)
        XCTAssertEqual(action(canContinue: true, canRetry: false), .resume)
        XCTAssertEqual(action(canContinue: false, canRetry: true), .retry)
        XCTAssertNil(action(canContinue: false, canRetry: false))
    }

    func testOnlyAFailureWithoutContinueKeepsAWayToTryAgain() {
        XCTAssertTrue(Card.keepsRetry(Message(id: 1, failure: .init(canContinue: false))))
        XCTAssertFalse(Card.keepsRetry(Message(id: 1, failure: .init(canContinue: true))))
        XCTAssertFalse(Card.keepsRetry(Message(id: 1)))
    }

    func testRetryFindsTheFailureOfTheLastQuestion() {
        let records = [Message(id: 1, outgoing: true), Message(id: 2, failure: .init(canContinue: true)), Message(id: 3), Message(id: 4, outgoing: true)]
        XCTAssertNil(Card.live(in: records))
        XCTAssertEqual(Card.live(in: records, before: 4)?.id, 2)
        XCTAssertEqual(Card.live(in: Array(records.prefix(3)))?.id, 2)
        XCTAssertNil(Card.live(in: records, before: 2))
        XCTAssertNil(Card.live(in: records, before: 99), "an unknown message means the end of the chat")
        XCTAssertNil(Card.live(in: [Message]()))
    }

    func testAFailureIsFollowedByTheNextQuestionOnly() {
        let records = [Message(id: 1, outgoing: true), Message(id: 2, failure: .init(canContinue: true)), Message(id: 3), Message(id: 4, outgoing: true), Message(id: 5)]
        XCTAssertTrue(Card.followed(2, in: records))
        XCTAssertFalse(Card.followed(2, in: Array(records.prefix(3))))
        XCTAssertFalse(Card.followed(4, in: records), "its own message doesn't count")
        XCTAssertFalse(Card.followed(5, in: records))
        XCTAssertFalse(Card.followed(99, in: records))
    }

    func testTheRetryCommand() {
        let question = Message(id: 1, outgoing: true)
        let interrupted = [question, Message(id: 2, failure: .init(canContinue: true))]
        let failed = [question, Message(id: 2, failure: .init(canContinue: false))]
        XCTAssertEqual(command([question]), .pass)
        XCTAssertEqual(command(interrupted, canRetry: [2]), .run(2, .resume), "the question isn't asked again when the answer can continue")
        XCTAssertEqual(command(interrupted), .run(2, .resume))
        XCTAssertEqual(command(failed, canRetry: [2]), .run(2, .retry))
        XCTAssertEqual(command(failed, canRetry: [1]), .pass)
        XCTAssertEqual(command(interrupted, ran: [2]), .ignore)
        XCTAssertEqual(command(failed, canRetry: [2], ran: [2]), .ignore)
        XCTAssertEqual(command(failed + [Message(id: 3, outgoing: true)], canRetry: [2]), .pass)
        XCTAssertEqual(command(failed + [Message(id: 3, outgoing: true)], before: 3, canRetry: [2]), .run(2, .retry))
    }
}

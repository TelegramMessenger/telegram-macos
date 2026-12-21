import XCTest
import LocalAgent
import LoomCore
@testable import AIAssistantUI

final class AIAssistantFailureCardTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func failure(turn: String?, canContinue: Bool, completed: Int = 3) throws -> LocalAgentTurnFailure {
        var object: [String: Any] = [
            "summary": canContinue ? "The reply was interrupted. Completed steps: \(completed). Send /continue to resume from the last safe step." : "The model stopped responding. Send your message again.",
            "details": "agent(status: 502, message: \"custom returned a server error on all 3 attempts. Send /retry or /model\")",
            "completed": completed,
            "canContinue": canContinue,
        ]
        if let turn { object["turn"] = turn }
        return try JSONDecoder().decode(LocalAgentTurnFailure.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func history() -> AIAssistantHistory {
        AIAssistantHistory(directory: directory, persistent: false)
    }

    func testOneFailureLeavesOneCardRecordAndNoPlainError() throws {
        let history = history()
        let asked = history.append(outgoing: true, text: "Rename the files in Downloads")
        let interrupted = try failure(turn: "turn-1", canContinue: true)
        let first = try XCTUnwrap(AIAssistantChatContents.failureRecord(interrupted, in: history))
        let again = try XCTUnwrap(AIAssistantChatContents.failureRecord(interrupted, in: history))
        XCTAssertEqual(again.id, first.id)
        XCTAssertEqual(history.records.map(\.id), [asked.id, first.id])
        XCTAssertEqual(first.kind, .error)
        XCTAssertEqual(first.text, interrupted.summary)
        XCTAssertEqual(first.failure, interrupted)
        XCTAssertEqual(history.records.filter { $0.kind == .error }.count, 1)
        XCTAssertNil(AIAssistantChatContents.failureRecord(nil, in: history), "a turn without a failure falls back to the plain error report")
        XCTAssertEqual(history.records.count, 2)
    }

    func testContinueWhenTheFailureOffersItAndRetryOtherwise() throws {
        let interrupted = try failure(turn: "a", canContinue: true)
        let stopped = try failure(turn: "b", canContinue: false, completed: 0)
        XCTAssertEqual(AIAssistantFailureCard.action(.init(failure: interrupted, canRetry: false, spent: false, running: false)), .resume)
        XCTAssertEqual(AIAssistantFailureCard.action(.init(failure: interrupted, canRetry: true, spent: false, running: false)), .resume)
        XCTAssertEqual(AIAssistantFailureCard.action(.init(failure: stopped, canRetry: true, spent: false, running: false)), .retry)
        XCTAssertNil(AIAssistantFailureCard.action(.init(failure: stopped, canRetry: false, spent: false, running: false)))

        let history = history()
        history.append(outgoing: true, text: "hi")
        let resumable = try XCTUnwrap(AIAssistantChatContents.failureRecord(interrupted, in: history))
        let retryable = try XCTUnwrap(AIAssistantChatContents.failureRecord(stopped, in: history))
        XCTAssertFalse(AIAssistantFailureCard.keepsRetry(resumable), "a turn whose tools ran never keeps a way to resubmit the original")
        XCTAssertTrue(AIAssistantFailureCard.keepsRetry(retryable))

        let state = AIAssistantFailureCard.state(.init(failure: interrupted, canRetry: false, spent: false, running: true), revision: 4)
        XCTAssertEqual(state, .record([
            "summary": .string(interrupted.summary), "details": .string(interrupted.details), "completed": .int(3),
            "canContinue": .bool(true), "canRetry": .bool(false), "spent": .bool(false), "running": .bool(true), "revision": .int(4),
        ]))
    }

    func testRetryCommandContinuesAfterAFailureThatOffersContinue() throws {
        let history = history()
        history.append(outgoing: true, text: "Send the report to Anna")
        let card = try XCTUnwrap(AIAssistantChatContents.failureRecord(try failure(turn: "t", canContinue: true), in: history))
        history.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: "activity", width: 0, height: 0, data: "{}"))
        let route = AIAssistantFailureCard.retryCommand(history.records, canRetry: { _ in true }, ran: { _ in false })
        XCTAssertEqual(route, .run(card.id, .resume), "/retry never resubmits the original prompt when /continue is offered")

        let queued = history.append(outgoing: true, text: "/retry")
        XCTAssertEqual(AIAssistantFailureCard.retryCommand(history.records, before: queued.id, canRetry: { _ in false }, ran: { _ in false }), .run(card.id, .resume))
        XCTAssertEqual(AIAssistantFailureCard.retryCommand(history.records, canRetry: { _ in false }, ran: { _ in false }), .pass)
        XCTAssertTrue(AIAssistantFailureCard.followed(card.id, in: history.records))
    }

    func testRetryCommandRetriesOnceAndPassesWithoutACard() throws {
        let history = history()
        XCTAssertEqual(AIAssistantFailureCard.retryCommand(history.records, canRetry: { _ in true }, ran: { _ in false }), .pass)
        history.append(outgoing: true, text: "What's on my calendar?")
        let card = try XCTUnwrap(AIAssistantChatContents.failureRecord(try failure(turn: "r", canContinue: false, completed: 0), in: history))
        XCTAssertFalse(AIAssistantFailureCard.followed(card.id, in: history.records))
        XCTAssertEqual(AIAssistantFailureCard.retryCommand(history.records, canRetry: { $0 == card.id }, ran: { _ in false }), .run(card.id, .retry))
        XCTAssertEqual(AIAssistantFailureCard.retryCommand(history.records, canRetry: { _ in true }, ran: { $0 == card.id }), .ignore, "a second /retry while the first runs does nothing")
        XCTAssertEqual(AIAssistantFailureCard.retryCommand(history.records, canRetry: { _ in false }, ran: { _ in false }), .pass)
        history.append(outgoing: true, text: "never mind")
        XCTAssertEqual(AIAssistantFailureCard.retryCommand(history.records, canRetry: { _ in true }, ran: { _ in false }), .pass)
        XCTAssertNil(AIAssistantFailureCard.live(in: history.records))
    }
}

import XCTest
import Foundation
import TelegramCore
import InputView
import LoomCore
@testable import PollResultsUI

final class AnonymousPollOptionsTests: XCTestCase {
    private let accountId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))

    private func poll(_ fields: [String: Value] = [:]) -> TelegramMediaPoll {
        let options: Value = [["id": "first", "text": "First"], ["id": "second", "text": "Second"]]
        let draft = fields.merging(["question": "Question", "options": options]) { $1 }
        return NewPollState(draft: LoomRecord(draft), media: [:]).media(accountPeerId: accountId)
    }

    func testOrdinaryAnonymousPollRemainsAnonymous() {
        let poll = poll()
        XCTAssertEqual(poll.publicity, .anonymous)
        XCTAssertFalse(poll.openAnswers)
        XCTAssertEqual(poll.kind, .poll(multipleAnswers: false))
        XCTAssertEqual(poll.text, "Question")
        XCTAssertEqual(poll.options.map { $0.text }, ["First", "Second"])
    }

    func testQuizKeepsOriginalOptionIndicesAndDoesNotSubmitAnEmptyFirstOption() {
        let options = ["   ", "  First ", "Second", "   "].enumerated().map { index, text in
            NewPollOption(identifier: String(index), textState: .init(string: text), selected: true)
        }
        let draft = NewPollState(fields: ["mode": "quiz", "allowAddingOptions": true], options: options)
        let poll = draft.media(accountPeerId: accountId)
        XCTAssertEqual(poll.options.map(\.text), ["First", "Second"])
        XCTAssertEqual(poll.options.map(\.opaqueIdentifier), [Data("1".utf8), Data("2".utf8)])
        XCTAssertEqual(poll.correctAnswers, [Data("2".utf8)])
        XCTAssertNil(draft.addedOption(existingOptionCount: 4, accountPeerId: accountId, timestamp: 100, isPremium: false))
    }

    func testEveryModeKeepsItsPrivacyOpenAnswersAndDuration() {
        let kinds: [(Value, TelegramMediaPollKind)] = [
            (.null, .poll(multipleAnswers: false)), ("newMode", .poll(multipleAnswers: false)),
            ("multiple", .poll(multipleAnswers: true)), ("quiz", .quiz(multipleAnswers: false)),
        ]
        for (mode, kind) in kinds {
            for anonymous in [false, true] {
                func sent(_ limits: [String: Value], adding: Bool = true) -> TelegramMediaPoll {
                    let fields: [String: Value] = ["mode": mode, "isAnonymous": .bool(anonymous), "allowAddingOptions": .bool(adding), "hideResults": true]
                    let poll = poll(fields.merging(limits) { $1 })
                    XCTAssertEqual(poll.publicity, anonymous ? .anonymous : .public)
                    XCTAssertEqual(poll.openAnswers, adding && !anonymous)
                    XCTAssertEqual(poll.kind, kind)
                    XCTAssertEqual(poll.options.map { $0.addedBy }, [accountId, accountId])
                    return poll
                }
                let off = sent(["deadlineDate": 1_900_000_000, "deadlineTimeout": 3600, "limitDuration": false], adding: false)
                XCTAssertNil(off.deadlineDate)
                XCTAssertNil(off.deadlineTimeout)
                XCTAssertFalse(off.hideResultsUntilClose)
                let dated = sent(["deadlineDate": 1_900_000_000, "limitDuration": true])
                XCTAssertEqual(dated.deadlineDate, 1_900_000_000)
                XCTAssertGreaterThan(dated.deadlineTimeout ?? 0, 0)
                XCTAssertTrue(dated.hideResultsUntilClose)
                let relative = sent(["deadlineTimeout": 3600, "limitDuration": true])
                XCTAssertNil(relative.deadlineDate)
                XCTAssertEqual(relative.deadlineTimeout, 3600)
                XCTAssertTrue(relative.hideResultsUntilClose)
            }
        }
    }

    func testAnAgentReplyIsReadFromTheTextAroundIt() {
        let payload = PollAgentPayload(kind: "poll", question: "Q", options: ["a", "b"], questionLimit: 255, optionLimit: 100)
        let answer = #"{"question":"A \"}\" {?","options":["x","y"]}"#
        for text in [answer, "Done: " + answer, answer + " I kept {both} options.", #"A 5" screen: "# + answer] {
            XCTAssertEqual(payload.decode(text)?.question, #"A "}" {?"#, text)
        }
        XCTAssertNil(payload.decode("No poll here }{"))
    }
}

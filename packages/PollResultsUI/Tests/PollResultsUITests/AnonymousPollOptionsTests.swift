import XCTest
import Foundation
import Postbox
import TelegramCore
import InputView
import InputDataUI
@testable import PollResultsUI

final class AnonymousPollOptionsTests: XCTestCase {
    private let accountId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))

    private func modes(anonymous: Bool) -> [NewPollMode] {
        [.normal(anonymous: anonymous), .multiple(anonymous: anonymous), .quiz(anonymous: anonymous)]
    }

    private func state(mode: NewPollMode = .normal(anonymous: true), allowAddingOptions: Bool = false) -> NewPollState {
        NewPollState(
            options: [
                NewPollOption(identifier: "first", textState: .init(string: "First"), selected: false),
                NewPollOption(identifier: "second", textState: .init(string: "Second"), selected: false),
            ],
            mode: mode,
            textState: .init(string: "Question"),
            allowAddingOptions: allowAddingOptions
        )
    }

    func testOrdinaryAnonymousPollRemainsAnonymous() {
        let poll = state().media(accountPeerId: accountId)
        XCTAssertEqual(poll.publicity, .anonymous)
        XCTAssertFalse(poll.openAnswers)
        XCTAssertEqual(poll.kind, .poll(multipleAnswers: false))
        XCTAssertEqual(poll.text, "Question")
        XCTAssertEqual(poll.options.map { $0.text }, ["First", "Second"])
    }

    func testOpenAnswersRespectPollPublicity() {
        for mode in modes(anonymous: false) + modes(anonymous: true) {
            let poll = state(mode: mode, allowAddingOptions: true).media(accountPeerId: accountId)
            XCTAssertEqual(poll.publicity, mode.isAnonymous ? .anonymous : .public)
            XCTAssertEqual(poll.openAnswers, !mode.isAnonymous)
            XCTAssertEqual(poll.kind, mode.kind)
            XCTAssertEqual(poll.options.map { $0.addedBy }, [accountId, accountId])
        }
    }

    func testQuizKeepsOriginalOptionIndicesAndDoesNotSubmitAnEmptyFirstOption() {
        var draft = state(mode: .quiz(anonymous: true), allowAddingOptions: true)
        draft.options = ["   ", "  First ", "Second", "   "].enumerated().map { index, text in
            NewPollOption(identifier: String(index), textState: .init(string: text), selected: true)
        }
        let poll = draft.media(accountPeerId: accountId)
        XCTAssertEqual(poll.options.map(\.text), ["First", "Second"])
        XCTAssertEqual(poll.options.map(\.opaqueIdentifier), [Data("1".utf8), Data("2".utf8)])
        XCTAssertEqual(poll.correctAnswers, [Data("2".utf8)])
        XCTAssertNil(draft.addedOption(existingOptionCount: 4, accountPeerId: accountId, timestamp: 100, isPremium: false))
    }

    func testDurationDisabledOmitsDeadlineAndHiddenResultsAcrossPrivacyModes() {
        for mode in modes(anonymous: false) + modes(anonymous: true) {
            var current = state(mode: mode, allowAddingOptions: true)
            current.deadlineDate = Date(timeIntervalSince1970: 1_900_000_000)
            current.deadlineTimeout = 3600
            current.hideResults = true
            current.limitDuration = false
            let poll = current.media(accountPeerId: accountId)
            XCTAssertNil(poll.deadlineDate)
            XCTAssertNil(poll.deadlineTimeout)
            XCTAssertFalse(poll.hideResultsUntilClose)
            XCTAssertEqual(poll.openAnswers, !mode.isAnonymous)
            XCTAssertEqual(poll.publicity, mode.isAnonymous ? .anonymous : .public)
        }
    }

    func testDurationEnabledPreservesDeadlineAndHiddenResultsAcrossPrivacyModes() {
        for mode in modes(anonymous: false) + modes(anonymous: true) {
            var current = state(mode: mode, allowAddingOptions: true)
            current.deadlineDate = Date(timeIntervalSince1970: 1_900_000_000)
            current.hideResults = true
            current.limitDuration = true
            let poll = current.media(accountPeerId: accountId)
            XCTAssertEqual(poll.deadlineDate, 1_900_000_000)
            XCTAssertGreaterThan(poll.deadlineTimeout ?? 0, 0)
            XCTAssertTrue(poll.hideResultsUntilClose)
            XCTAssertEqual(poll.openAnswers, !mode.isAnonymous)
            current.deadlineDate = nil
            current.deadlineTimeout = 3600
            let relativePoll = current.media(accountPeerId: accountId)
            XCTAssertNil(relativePoll.deadlineDate)
            XCTAssertEqual(relativePoll.deadlineTimeout, 3600)
            XCTAssertTrue(relativePoll.hideResultsUntilClose)
            XCTAssertEqual(relativePoll.openAnswers, !mode.isAnonymous)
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

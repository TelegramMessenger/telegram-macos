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
        return NewPollState(
            options: [
                NewPollOption(identifier: "first", textState: .init(string: "First"), selected: false),
                NewPollOption(identifier: "second", textState: .init(string: "Second"), selected: false),
            ],
            mode: mode,
            quizExplanation: .init(),
            textState: .init(string: "Question"),
            allowAddingOptions: allowAddingOptions
        )
    }

    func testOrdinaryAnonymousPollRemainsAnonymous() {
        let current = state()
        let poll = current.media(accountPeerId: accountId)
        XCTAssertEqual(poll.publicity, .anonymous)
        XCTAssertFalse(poll.openAnswers)
        XCTAssertEqual(poll.kind, .poll(multipleAnswers: false))
        XCTAssertEqual(poll.text, "Question")
        XCTAssertEqual(poll.options.map { $0.text }, ["First", "Second"])
    }

    func testPublicPollWithAddingOptionsKeepsItsPayload() {
        for mode in modes(anonymous: false) {
            let current = state(mode: mode, allowAddingOptions: true)
            let poll = current.media(accountPeerId: accountId)
            XCTAssertEqual(poll.publicity, .public)
            XCTAssertTrue(poll.openAnswers)
            XCTAssertEqual(poll.kind, mode.kind)
            XCTAssertEqual(poll.options.map { $0.addedBy }, [accountId, accountId])
        }
    }

    func testInvalidAnonymousStateCannotExportOpenAnswers() {
        for mode in modes(anonymous: true) {
            let invalid = state(mode: mode, allowAddingOptions: true)
            let poll = invalid.media(accountPeerId: accountId)
            XCTAssertEqual(poll.publicity, .anonymous)
            XCTAssertFalse(poll.openAnswers)
            XCTAssertEqual(poll.kind, mode.kind)
        }
    }

    func testDurationDisabledOmitsDeadlineAndHiddenResultsAcrossPrivacyModes() {
        for anonymous in [false, true] {
            for mode in modes(anonymous: anonymous) {
                var current = state(mode: mode, allowAddingOptions: true)
                current.deadlineDate = Date(timeIntervalSince1970: 1_900_000_000)
                current.deadlineTimeout = 3600
                current.hideResults = true
                current.limitDuration = false
                let poll = current.media(accountPeerId: accountId)
                XCTAssertNil(poll.deadlineDate)
                XCTAssertNil(poll.deadlineTimeout)
                XCTAssertFalse(poll.hideResultsUntilClose)
                XCTAssertEqual(poll.openAnswers, !anonymous)
                XCTAssertEqual(poll.publicity, anonymous ? .anonymous : .public)
            }
        }
    }

    func testDurationEnabledPreservesDeadlineAndHiddenResultsAcrossPrivacyModes() {
        for anonymous in [false, true] {
            for mode in modes(anonymous: anonymous) {
                var current = state(mode: mode, allowAddingOptions: true)
                current.deadlineDate = Date(timeIntervalSince1970: 1_900_000_000)
                current.hideResults = true
                current.limitDuration = true
                let poll = current.media(accountPeerId: accountId)
                XCTAssertEqual(poll.deadlineDate, 1_900_000_000)
                XCTAssertGreaterThan(poll.deadlineTimeout ?? 0, 0)
                XCTAssertTrue(poll.hideResultsUntilClose)
                XCTAssertEqual(poll.openAnswers, !anonymous)
                current.deadlineDate = nil
                current.deadlineTimeout = 3600
                let relativePoll = current.media(accountPeerId: accountId)
                XCTAssertNil(relativePoll.deadlineDate)
                XCTAssertEqual(relativePoll.deadlineTimeout, 3600)
                XCTAssertTrue(relativePoll.hideResultsUntilClose)
                XCTAssertEqual(relativePoll.openAnswers, !anonymous)
            }
        }
    }
}

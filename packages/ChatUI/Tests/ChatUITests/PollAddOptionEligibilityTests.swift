import XCTest
import Foundation
import Postbox
import TelegramCore
@testable import ChatUI

final class PollAddOptionEligibilityTests: XCTestCase {
    private let kinds: [TelegramMediaPollKind] = [.poll(multipleAnswers: false), .poll(multipleAnswers: true), .quiz(multipleAnswers: false)]

    private func results(selected: [Int], optionCount: Int = 2) -> TelegramMediaPollResults {
        TelegramMediaPollResults(voters: (0 ..< optionCount).map { i in TelegramMediaPollOptionVoters(selected: selected.contains(i), opaqueIdentifier: Data([UInt8(i)]), count: 1, isCorrect: false) }, totalVoters: 2, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false)
    }

    private func poll(openAnswers: Bool = true, revotingDisabled: Bool = false, isClosed: Bool = false, hideResults: Bool = false, kind: TelegramMediaPollKind = .poll(multipleAnswers: false), selected: [Int] = [], optionCount: Int = 2) -> TelegramMediaPoll {
        TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 1), publicity: .public, kind: kind, text: "Q", textEntities: [],
                          options: (0 ..< optionCount).map { i in TelegramMediaPollOption(text: "O\(i)", entities: [], opaqueIdentifier: Data([UInt8(i)]), date: nil, addedBy: nil) },
                          correctAnswers: nil, results: results(selected: selected, optionCount: optionCount), isClosed: isClosed, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0, openAnswers: openAnswers, revotingDisabled: revotingDisabled, hideResultsUntilClose: hideResults)
    }

    private func config(_ value: JSON?) -> AppConfiguration {
        var c = AppConfiguration.defaultValue
        if let value { c.data = .dictionary(["poll_answers_max": value]) } else { c.data = .dictionary([:]) }
        return c
    }

    func testLimitsConfigurationsKindsAndClosureGuards() {
        for (count, expected) in [(9, true), (10, false), (11, false)] {
            for selected in [[], [0]] {
                XCTAssertEqual(ChatPollActions.canAddOption(poll: poll(selected: selected, optionCount: count), isClosed: false, appConfiguration: .defaultValue), expected)
            }
        }
        for limit in [3, 15] {
            for kind in kinds {
                for revote in [false, true] {
                    for selected in [[], [0]] {
                        for count in [limit - 1, limit, limit + 1] {
                            XCTAssertEqual(ChatPollActions.canAddOption(poll: poll(revotingDisabled: revote, kind: kind, selected: selected, optionCount: count), isClosed: false, appConfiguration: config(.number(Double(limit)))), count < limit)
                        }
                    }
                }
            }
        }
        for limit in [0.0, -1.0] {
            XCTAssertFalse(ChatPollActions.canAddOption(poll: poll(selected: [0]), isClosed: false, appConfiguration: config(.number(limit))))
        }
        for cfg in [config(nil), config(.string("15"))] {
            XCTAssertTrue(ChatPollActions.canAddOption(poll: poll(optionCount: 9), isClosed: false, appConfiguration: cfg))
            XCTAssertFalse(ChatPollActions.canAddOption(poll: poll(optionCount: 10), isClosed: false, appConfiguration: cfg))
        }
        let locked = poll(revotingDisabled: true, selected: [0], optionCount: 10)
        XCTAssertTrue(ChatPollActions.canAddOption(poll: locked, isClosed: false, appConfiguration: config(.number(15))))
        XCTAssertFalse(ChatPollActions.canAddOption(poll: locked, isClosed: false, appConfiguration: config(.number(10))))

        for revote in [false, true] {
            for selected in [[], [0], [1]] {
                XCTAssertFalse(ChatPollActions.canAddOption(poll: poll(revotingDisabled: revote, isClosed: true, selected: selected), isClosed: true, appConfiguration: config(.number(15))))
                XCTAssertFalse(ChatPollActions.canAddOption(poll: poll(openAnswers: false, revotingDisabled: revote, selected: selected), isClosed: false, appConfiguration: config(.number(15))))
                XCTAssertFalse(ChatPollActions.canAddOption(poll: poll(revotingDisabled: revote, selected: selected), isClosed: true, appConfiguration: .defaultValue))
            }
            XCTAssertTrue(ChatPollActions.canAddOption(poll: poll(revotingDisabled: revote, hideResults: true, selected: [0]), isClosed: false, appConfiguration: .defaultValue))
            var updated = poll(revotingDisabled: revote)
            for selected in [[], [0], [1]] {
                let res = results(selected: selected); updated = updated.withUpdatedResults(res, min: false)
                XCTAssertTrue(ChatPollActions.canAddOption(poll: updated, isClosed: false, appConfiguration: .defaultValue))
                XCTAssertEqual(updated.results, res)
            }
        }
    }
}

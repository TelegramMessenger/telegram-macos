import Foundation
import TelegramCore
import XCTest
@testable import ChatMessageRules

final class PollAccessibilityTests: XCTestCase {
    private func percents(votes: [Int32?], selected: Int? = 0, isClosed: Bool = false, hideResults: Bool = false) -> [Int?] {
        let voters = votes.enumerated().compactMap { index, count in
            count.map { TelegramMediaPollOptionVoters(selected: index == selected, opaqueIdentifier: Data([UInt8(index)]), count: $0, isCorrect: false) }
        }
        let total = votes.compactMap { $0 }.reduce(0, +)
        let results = TelegramMediaPollResults(voters: voters, totalVoters: total, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false)
        let marks = [MessageTextEntity(range: 0..<1, type: .Spoiler)]
        let poll = TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: 1), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Q", textEntities: marks,
                                     options: votes.indices.map { TelegramMediaPollOption(text: "O\($0)", entities: marks, opaqueIdentifier: Data([UInt8($0)]), date: nil, addedBy: nil) },
                                     correctAnswers: nil, results: results, isClosed: isClosed, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0, openAnswers: false, revotingDisabled: false, hideResultsUntilClose: hideResults)
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let message = EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000,
                              flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil,
                              text: "", attributes: [], media: [poll], peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(),
                              associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        guard case let .poll(question, _, _, options, _, _) = ChatMessageAccessibility.kind(for: message),
              case let .poll(clear, _, _, shown, _, _) = ChatMessageAccessibility.kind(for: message, revealed: true) else { XCTFail("not a poll"); return [] }
        XCTAssertEqual([question] + options.map(\.text), ["\u{FFFC}"] + votes.indices.map { "\u{FFFC}\($0)" })
        XCTAssertEqual([clear] + shown.map(\.text), ["Q"] + votes.indices.map { "O\($0)" })
        return options.map(\.percent)
    }

    func testPercentagesMatchTheRoundedCardAndAddUpToAHundred() {
        XCTAssertEqual(percents(votes: [5, 3]), [62, 38])
        XCTAssertEqual(percents(votes: [1, 7]), [13, 87])
        XCTAssertEqual(percents(votes: [3, 3, 2], selected: nil, isClosed: true), [37, 37, 25])
    }

    func testResultsHiddenUntilCloseAreNotAnnounced() {
        XCTAssertEqual(percents(votes: [5, 3], hideResults: true), [nil, nil])
        XCTAssertEqual(percents(votes: [5, 3], isClosed: true, hideResults: true), [62, 38])
    }

    func testResultsStayHiddenBeforeVotingAndForOptionsWithoutCounts() {
        XCTAssertEqual(percents(votes: [5, 3], selected: nil), [nil, nil])
        XCTAssertEqual(percents(votes: [4, nil]), [100, nil])
    }
}

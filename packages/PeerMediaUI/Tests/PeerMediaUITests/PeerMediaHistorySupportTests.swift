import XCTest
import Postbox
import TelegramCore
import ChatHistoryModel
@testable import PeerMediaUI

final class PeerMediaHistorySupportTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(42))

    private func index(_ id: Int32, timestamp: Int32 = 1_700_000_000) -> MessageIndex {
        MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: timestamp + id)
    }

    func testNewerAtTopSnapsToUpperBoundUnlessHoleOrAlreadyAtTop() {
        let anchor = index(10)
        let current = ChatHistoryLocation.Navigation(index: .message(anchor), anchorIndex: .message(anchor), count: 100, side: .lower)

        let jumped = PeerMediaHistorySupport.nextLocation(
            direction: .newer,
            laterId: nil,
            earlierId: index(1),
            holeLater: false,
            anchorIndex: .message(anchor),
            currentLocation: current,
            anchorMessageIndex: { XCTFail("Should not inspect visible anchor when snapping to upperBound"); return nil }
        )
        XCTAssertEqual(jumped, ChatHistoryLocation.Navigation(index: .upperBound, anchorIndex: .upperBound, count: 100, side: .lower))

        let blockedByHole = PeerMediaHistorySupport.nextLocation(
            direction: .newer,
            laterId: nil,
            earlierId: index(1),
            holeLater: true,
            anchorIndex: .message(anchor),
            currentLocation: current,
            anchorMessageIndex: { anchor }
        )
        XCTAssertNil(blockedByHole)

        let alreadyTop = PeerMediaHistorySupport.nextLocation(
            direction: .newer,
            laterId: nil,
            earlierId: index(1),
            holeLater: false,
            anchorIndex: .upperBound,
            currentLocation: current,
            anchorMessageIndex: { anchor }
        )
        XCTAssertNil(alreadyTop)
    }

    func testOlderAndNewerAnchorPagingAndDuplicateLocationGuard() {
        let earlier = index(5)
        let anchor = index(20)
        let initial = PeerMediaHistorySupport.latestLocation

        XCTAssertNil(PeerMediaHistorySupport.nextLocation(
            direction: .older,
            laterId: nil,
            earlierId: nil,
            holeLater: false,
            anchorIndex: .upperBound,
            currentLocation: initial,
            anchorMessageIndex: { anchor }
        ))

        let older = PeerMediaHistorySupport.nextLocation(
            direction: .older,
            laterId: nil,
            earlierId: earlier,
            holeLater: false,
            anchorIndex: .upperBound,
            currentLocation: initial,
            anchorMessageIndex: { anchor }
        )
        let expected = ChatHistoryLocation.Navigation(index: .message(anchor), anchorIndex: .message(anchor), count: 100, side: .lower)
        XCTAssertEqual(older, expected)

        XCTAssertNil(PeerMediaHistorySupport.nextLocation(
            direction: .older,
            laterId: nil,
            earlierId: earlier,
            holeLater: false,
            anchorIndex: .upperBound,
            currentLocation: expected,
            anchorMessageIndex: { anchor }
        ))

        let newerWithLater = PeerMediaHistorySupport.nextLocation(
            direction: .newer,
            laterId: index(30),
            earlierId: nil,
            holeLater: false,
            anchorIndex: .message(earlier),
            currentLocation: initial,
            anchorMessageIndex: { anchor }
        )
        XCTAssertEqual(newerWithLater, expected)

        XCTAssertNil(PeerMediaHistorySupport.nextLocation(
            direction: .older,
            laterId: nil,
            earlierId: earlier,
            holeLater: false,
            anchorIndex: .upperBound,
            currentLocation: initial,
            anchorMessageIndex: { nil }
        ))
    }

    func testDecodeBase64OptionsRejectsMalformedElements() {
        let a = Data([0x01, 0x02])
        let b = Data([0x03, 0x04])
        XCTAssertEqual(PeerMediaHistorySupport.decodeBase64Options([a.base64EncodedString(), b.base64EncodedString()]), [a, b])
        XCTAssertEqual(PeerMediaHistorySupport.decodeBase64Options([]), [])
        XCTAssertNil(PeerMediaHistorySupport.decodeBase64Options([a.base64EncodedString(), "!!!not-base64!!!"]))
    }

    func testSelectedPollOptionsReturnsOnlySelectedIdentifiers() {
        let optA = Data([1])
        let optB = Data([2])
        let optC = Data([3])
        let poll = TelegramMediaPoll(
            pollId: MediaId(namespace: 0, id: 7),
            publicity: .anonymous,
            kind: .poll(multipleAnswers: true),
            text: "Question",
            textEntities: [],
            options: [
                TelegramMediaPollOption(text: "A", entities: [], opaqueIdentifier: optA, date: nil, addedBy: nil),
                TelegramMediaPollOption(text: "B", entities: [], opaqueIdentifier: optB, date: nil, addedBy: nil),
                TelegramMediaPollOption(text: "C", entities: [], opaqueIdentifier: optC, date: nil, addedBy: nil),
            ],
            correctAnswers: nil,
            results: TelegramMediaPollResults(
                voters: [
                    TelegramMediaPollOptionVoters(selected: true, opaqueIdentifier: optA, count: 1, isCorrect: false),
                    TelegramMediaPollOptionVoters(selected: false, opaqueIdentifier: optB, count: 2, isCorrect: false),
                    TelegramMediaPollOptionVoters(selected: true, opaqueIdentifier: optC, count: 3, isCorrect: false),
                ],
                totalVoters: 6,
                recentVoters: [],
                solution: nil,
                hasUnseenVotes: nil,
                canViewStats: false
            ),
            isClosed: false,
            deadlineTimeout: nil,
            deadlineDate: nil,
            pollHash: 0
        )
        XCTAssertEqual(PeerMediaHistorySupport.selectedPollOptions(in: poll), Set([optA, optC]))

        let emptyPoll = TelegramMediaPoll(
            pollId: MediaId(namespace: 0, id: 8),
            publicity: .anonymous,
            kind: .poll(multipleAnswers: false),
            text: "Empty",
            textEntities: [],
            options: [],
            correctAnswers: nil,
            results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
            isClosed: false,
            deadlineTimeout: nil,
            deadlineDate: nil,
            pollHash: 0
        )
        XCTAssertEqual(PeerMediaHistorySupport.selectedPollOptions(in: emptyPoll), Set())
    }
}

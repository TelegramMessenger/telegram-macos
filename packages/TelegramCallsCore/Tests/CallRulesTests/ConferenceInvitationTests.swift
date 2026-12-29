import TelegramCore
import XCTest
@testable import CallRules

final class ConferenceInvitationTests: XCTestCase {
    private func id(_ value: Int64) -> EnginePeer.Id {
        EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(value))
    }

    func testEachPeerIsInvitedOnceInOrder() {
        XCTAssertEqual(conferenceInvitationPeerIds([id(3), id(1), id(3), id(2), id(1)]), [id(3), id(1), id(2)])
    }

    func testCapacityCountsInvitedPeersWhoAreNotInTheCallYet() {
        XCTAssertEqual(conferenceInvitationCapacity(limit: 10, participantCount: 0, participantPeerIds: [], invitedPeerIds: []), 9)
        XCTAssertEqual(conferenceInvitationCapacity(limit: 10, participantCount: 3, participantPeerIds: [id(1), id(2)], invitedPeerIds: [id(2), id(4), id(4)]), 6)
        XCTAssertEqual(conferenceInvitationCapacity(limit: 2, participantCount: 5, participantPeerIds: [], invitedPeerIds: [id(4)]), 0)
    }

    func testAnInvitationExpiresAtTheServersTimeAfterTheTimeout() {
        let sentAt: Int32 = 1_800_000_000
        XCTAssertFalse(conferenceInvitationHasExpired(sentAt: sentAt, timeout: 30, now: sentAt + 29))
        XCTAssertTrue(conferenceInvitationHasExpired(sentAt: sentAt, timeout: 30, now: sentAt + 30))
        XCTAssertFalse(conferenceInvitationHasExpired(sentAt: sentAt, timeout: 30, now: sentAt - 7200))
    }
}

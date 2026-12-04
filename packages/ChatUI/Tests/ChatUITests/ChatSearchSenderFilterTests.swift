import XCTest
import Postbox
import TelegramCore
@testable import ChatUI

final class ChatSearchSenderFilterTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))

    func testRemovingFromClearsTheSender() {
        let state = CSearchContextState(tokenState: .from(query: "Member", complete: true), peerId: peerId)
        XCTAssertNil(state.updatedTokenState(.none).peerId)
        XCTAssertNil(state.updatedTokenState(.from(query: "", complete: false)).peerId)
        XCTAssertNil(state.updatedTokenState(.from(query: "Other", complete: false)).peerId)
        XCTAssertEqual(state.updatedTokenState(.from(query: "Member", complete: true)).peerId, peerId)
    }

    func testSenderIdentityParticipatesInEquality() {
        let state = CSearchContextState(tokenState: .from(query: "Member", complete: true), peerId: peerId)
        XCTAssertNotEqual(state, state.updatedPeerId(nil))
        XCTAssertNotEqual(state, state.updatedPeerId(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(43))))
        XCTAssertEqual(state, state.updatedPeerId(peerId))
    }

    func testSelectingAndRemovingDifferentSendersDoesNotRetainTheFirst() {
        let other = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(43))
        let selected = CSearchContextState().updatedPeerId(peerId).updatedTokenState(.from(query: "Member", complete: true))
        let editing = selected.updatedTokenState(.from(query: "", complete: false))
        XCTAssertNil(editing.peerId)
        let reselected = editing.updatedPeerId(other).updatedTokenState(.from(query: "Other", complete: true))
        XCTAssertEqual(reselected.peerId, other)
        let cleared = reselected.updatedTokenState(.none)
        XCTAssertEqual(cleared, CSearchContextState())
    }
}

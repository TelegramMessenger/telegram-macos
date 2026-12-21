import XCTest
import TelegramCore
import Localization
@testable import PrivateCallScreen

final class PeerCallStateTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        _ = TestStrings.loaded
    }

    func testEnglishStringsLoaded() {
        XCTAssertTrue(TestStrings.loaded)
        XCTAssertNotEqual(L.call.statusBusy, "Call.StatusBusy")
        XCTAssertNotEqual(L.call.statusBusy, L.call.statusEnded)
    }

    func testDefaultStateHasNoWarnings() {
        let state = PeerCallState()
        XCTAssertEqual(state.externalState.remoteBatteryLevel, .normal)
        XCTAssertEqual(state.externalState.remoteAudioState, .active)
        XCTAssertFalse(state.externalState.isMuted)
    }

    func testSecretKey() {
        XCTAssertEqual(makeState(makeExternal(.active(startTime: 0, reception: 2, emoji: "🐱🐶🐭🐹"))).secretKey, "🐱🐶🐭🐹")
        XCTAssertEqual(makeState(makeExternal(.reconnecting(startTime: 0, reception: 0, emoji: "🐱"))).secretKey, "🐱")
        for callState in [ExternalPeerCallState.State.waiting, .ringing, .connecting, .requesting(ringing: true), .terminated(nil)] {
            XCTAssertNil(makeState(makeExternal(callState)).secretKey, "\(callState)")
        }
    }

    func testRecall() {
        XCTAssertTrue(PeerCallSessionTerminationReason.ended(.busy).recall)
        XCTAssertTrue(PeerCallSessionTerminationReason.error(.disconnected).recall)
        XCTAssertFalse(PeerCallSessionTerminationReason.ended(.hungUp).recall)
        XCTAssertFalse(PeerCallSessionTerminationReason.ended(.missed).recall)
        XCTAssertFalse(PeerCallSessionTerminationReason.ended(.switchedToConference).recall)
        XCTAssertFalse(PeerCallSessionTerminationReason.error(.generic).recall)
        XCTAssertFalse(PeerCallSessionTerminationReason.error(.privacyRestricted).recall)
        XCTAssertFalse(PeerCallSessionTerminationReason.error(.notSupportedByPeer(isVideo: true)).recall)
        XCTAssertFalse(PeerCallSessionTerminationReason.error(.serverProvided(text: "")).recall)
    }
}

final class PeerCallStateApplyTests: XCTestCase {
    func testApplyKeepsLocalUiState() {
        var state = makeState(makeExternal(.ringing), peer: makeUser(firstName: "Anna"))
        state.mouseInside = false
        let updated = peerCallState(state, applying: makeExternal(.connecting, isMuted: true))
        XCTAssertFalse(updated.mouseInside)
        XCTAssertEqual(updated.peer?.id, state.peer?.id)
        XCTAssertEqual(updated.externalState.state, .connecting)
        XCTAssertTrue(updated.externalState.isMuted)
        XCTAssertTrue(updated.hasExternalState)
        XCTAssertFalse(state.hasExternalState)
    }
}

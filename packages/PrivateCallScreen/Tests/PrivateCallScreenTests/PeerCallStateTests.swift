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

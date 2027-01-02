import XCTest
import TelegramCallsCore
import TelegramCore
import Localization
@testable import CallsUI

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
        XCTAssertNil(state.call)
        XCTAssertFalse(state.canBeRemoved)
        XCTAssertTrue(state.mouseInside)
    }
}

final class PeerCallStateApplyTests: XCTestCase {
    func testApplyKeepsLocalUiState() {
        var state = makeState(makeCall(.ringing), peer: makeUser(firstName: "Anna"), known: false)
        state.mouseInside = false
        var updated = state
        updated.apply(makeCall(.connecting(nil), isMuted: true), canBeRemoved: false, supportsConference: true)
        XCTAssertFalse(updated.mouseInside)
        XCTAssertEqual(updated.peer?.id, state.peer?.id)
        XCTAssertEqual(updated.call?.state, .connecting(nil))
        XCTAssertEqual(updated.call?.isMuted, true)
        XCTAssertNotNil(updated.call)
        XCTAssertNil(state.call)
    }
}

import XCTest
import Postbox
import SwiftSignalKit
import LoomAppKit; import Colors
import TelegramContext
import TelegramCore
import TelegramTheme
@testable import CallsUI
import InputDataUI

final class CallsAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.callsRequestOrJoinConferenceCall)
        AppActions.unregister(.phoneCallSelectModalPeers)
        super.tearDown()
    }

    func testCallsAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(GroupCallInfo, InternalGroupCallReference), Signal<ConferenceCallJoinResult, NoError>>.callsRequestOrJoinConferenceCall.name, "calls.requestOrJoinConferenceCall")
        XCTAssertEqual(AppAction<(PlatformWindow, String, Set<PeerId>), Signal<[PeerId], NoError>>.phoneCallSelectModalPeers.name, "phoneCall.selectModalPeers")
        AppActions.register(.callsRequestOrJoinConferenceCall) { _, _ in .single(.fail) }
        AppActions.register(.phoneCallSelectModalPeers) { _, _ in .single([]) }
        XCTAssertTrue(AppActions.isRegistered(.callsRequestOrJoinConferenceCall))
        XCTAssertTrue(AppActions.isRegistered(.phoneCallSelectModalPeers))
    }
}

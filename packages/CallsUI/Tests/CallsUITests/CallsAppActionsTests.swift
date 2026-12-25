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
        super.tearDown()
    }

    func testCallsAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(GroupCallInfo, InternalGroupCallReference), Signal<ConferenceCallJoinResult, NoError>>.callsRequestOrJoinConferenceCall.name, "calls.requestOrJoinConferenceCall")
        AppActions.register(.callsRequestOrJoinConferenceCall) { _, _ in .single(.fail) }
        XCTAssertTrue(AppActions.isRegistered(.callsRequestOrJoinConferenceCall))
    }
}

import XCTest
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
@testable import CallsUI

final class CallsAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.callsRequestOrJoinConferenceCall)
        AppActions.unregister(.callsMakeShareLinkModal)
        AppActions.unregister(.phoneCallSelectModalPeers)
        AppActions.unregister(.phoneCallRequestOrJoinConferenceCall)
        super.tearDown()
    }

    func testCallsAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(GroupCallInfo, InternalGroupCallReference), Signal<GroupCallJoinResult, NoError>>.callsRequestOrJoinConferenceCall.name, "calls.requestOrJoinConferenceCall")
        XCTAssertEqual(AppAction<(String, TelegramPresentationTheme, Set<PeerId>), ModalViewController?>.callsMakeShareLinkModal.name, "calls.makeShareLinkModal")
        XCTAssertEqual(AppAction<(Window, String, Set<PeerId>), Signal<[PeerId], NoError>>.phoneCallSelectModalPeers.name, "phoneCall.selectModalPeers")
        XCTAssertEqual(AppAction<(GroupCallInfo, InternalGroupCallReference), Signal<ConferenceCallJoinResult, NoError>>.phoneCallRequestOrJoinConferenceCall.name, "phoneCall.requestOrJoinConferenceCall")
        AppActions.register(.callsRequestOrJoinConferenceCall) { _, _ in .single(.fail) }
        AppActions.register(.callsMakeShareLinkModal) { _, _ in nil }
        AppActions.register(.phoneCallSelectModalPeers) { _, _ in .single([]) }
        AppActions.register(.phoneCallRequestOrJoinConferenceCall) { _, _ in .single(.fail) }
        XCTAssertTrue(AppActions.isRegistered(.callsRequestOrJoinConferenceCall))
        XCTAssertTrue(AppActions.isRegistered(.callsMakeShareLinkModal))
        XCTAssertTrue(AppActions.isRegistered(.phoneCallSelectModalPeers))
        XCTAssertTrue(AppActions.isRegistered(.phoneCallRequestOrJoinConferenceCall))
    }
}

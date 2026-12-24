import XCTest
import Foundation
import LoomCore
import LoomUI
import PlatformServices; import Colors
import TelegramContext
@testable import TelegramCallsCore

final class CallsCoreAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.callsCorePresentUpgradedConferenceCall)
        AppActions.unregister(.callsCoreCachedGroupCallContexts)
        super.tearDown()
    }

    func testCallsCoreAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(any SharedAccountContextProtocol, PresentationGroupCall, PlatformWindow), Void>.callsCorePresentUpgradedConferenceCall.name, "callsCore.presentUpgradedConferenceCall")
        XCTAssertEqual(AppAction<Void, AccountGroupCallContextCacheImpl>.callsCoreCachedGroupCallContexts.name, "callsCore.cachedGroupCallContexts")
        AppActions.register(.callsCorePresentUpgradedConferenceCall) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.callsCorePresentUpgradedConferenceCall))
    }
}

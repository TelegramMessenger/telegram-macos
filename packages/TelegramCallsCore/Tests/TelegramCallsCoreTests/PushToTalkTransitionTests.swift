import XCTest
@testable import TelegramCallsCore

final class PushToTalkTransitionTests: XCTestCase {
    func testPressWhileConnectedAndMutedOpensMic() {
        let transition = pushToTalkTransition(.speaking, isConnected: true, isMuted: true, canUnmute: true, isActive: false)
        XCTAssertEqual(transition, PushToTalkTransition(action: .muted(isPushToTalkActive: true), isActive: true))
    }

    func testPressWithoutPermissionToUnmuteDoesNothing() {
        XCTAssertEqual(pushToTalkTransition(.speaking, isConnected: true, isMuted: true, canUnmute: false, isActive: false), PushToTalkTransition(action: nil, isActive: false))
        XCTAssertEqual(pushToTalkTransition(.speaking, isConnected: true, isMuted: true, canUnmute: nil, isActive: false), PushToTalkTransition(action: nil, isActive: false))
    }

    func testPressWhileReconnectingDoesNotOpenMic() {
        XCTAssertEqual(pushToTalkTransition(.speaking, isConnected: false, isMuted: true, canUnmute: true, isActive: false), PushToTalkTransition(action: nil, isActive: false))
    }

    func testReleaseWhileConnectedClosesMic() {
        let transition = pushToTalkTransition(.waiting, isConnected: true, isMuted: false, canUnmute: true, isActive: true)
        XCTAssertEqual(transition, PushToTalkTransition(action: .muted(isPushToTalkActive: false), isActive: false))
    }

    func testReleaseWhileReconnectingClosesMic() {
        let transition = pushToTalkTransition(.waiting, isConnected: false, isMuted: false, canUnmute: true, isActive: true)
        XCTAssertEqual(transition, PushToTalkTransition(action: .muted(isPushToTalkActive: false), isActive: false))
    }

    func testReleaseWithoutActivePressLeavesManualUnmuteAlone() {
        XCTAssertEqual(pushToTalkTransition(.waiting, isConnected: true, isMuted: false, canUnmute: true, isActive: false), PushToTalkTransition(action: nil, isActive: false))
    }

    func testToggle() {
        XCTAssertEqual(pushToTalkTransition(.toggle, isConnected: true, isMuted: true, canUnmute: true, isActive: false).action, .unmuted)
        XCTAssertNil(pushToTalkTransition(.toggle, isConnected: true, isMuted: true, canUnmute: false, isActive: false).action)
        XCTAssertEqual(pushToTalkTransition(.toggle, isConnected: true, isMuted: false, canUnmute: nil, isActive: false).action, .muted(isPushToTalkActive: false))
        XCTAssertNil(pushToTalkTransition(.toggle, isConnected: false, isMuted: true, canUnmute: true, isActive: false).action)
    }
}

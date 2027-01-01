import XCTest
import PlatformServices; import LoomUI; import Colors
import TelegramContext
import TelegramCore
import TelegramCallsCore
import LottiePlayer
import TelegramTheme
import TelegramUtils
@testable import GroupCallScreenUI

final class GroupCallScreenAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.groupCallIsExternalChatOpen)
        super.tearDown()
    }

    #if !canImport(AppKit)
    func testGroupCallPinFollowsTheWindowStackingRequest() throws {
        let window = makeGroupWindow(isStream: false)
        try XCTUnwrap(window as? LoomPresentedWindow).staysOnTop = true
        XCTAssertTrue(window.isPinned)
    }

    func testGroupCallWindowUsesFullDisplayAndRelativePixelGrid() {
        let usual = Platform.current, scale = System.backingScale
        defer { Platform.install(usual); System.updateScaleFactor(scale) }
        Platform.install(Platform.headless())
        XCTAssertEqual(makeGroupWindow(isStream: false).frame.origin, CGPoint(x: 100, y: 100))
        let frame = CGRect(x: -1000.25, y: 25.125, width: 1001, height: 701)
        let screens = [PlatformScreen(displayID: 1, frame: frame, visibleFrame: CGRect(x: frame.minX, y: frame.minY + 30, width: frame.width, height: frame.height - 30), backingScaleFactor: 2)]
        Platform.install(Platform.headless(screens: PlatformScreensStore(initial: screens, readLayout: { screens }, readScreens: { $0 }, observeChanges: { _ in PlatformBlockObservation {} })))
        System.updateScaleFactor(2)
        XCTAssertEqual(makeGroupWindow(isStream: false).frame, CGRect(x: -689.75, y: 75.625, width: 380, height: 600))
        XCTAssertEqual(makeGroupWindow(isStream: true).frame, CGRect(x: -689.75, y: 185.625, width: 380, height: 380))
    }
    #endif

    func testGroupCallScreenAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<Void, Bool>.groupCallIsExternalChatOpen.name, "groupCall.isExternalChatOpen")
        AppActions.register(.groupCallIsExternalChatOpen) { _, _ in false }
        XCTAssertTrue(AppActions.isRegistered(.groupCallIsExternalChatOpen))
    }
}

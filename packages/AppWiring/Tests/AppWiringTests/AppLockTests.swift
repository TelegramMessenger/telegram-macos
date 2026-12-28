import Foundation
import InputDataUI
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import Strings
import TelegramCore
import TelegramMedia
import XCTest
@testable import AppWiring
@testable import NotificationsCore

final class AppLockTests: WiringTestCase {
    func testNothingIsChangedBeforeTheLockIsKnownAndWhileItIsClosed() throws {
        let context = try account(), lock = context.sharedContext.lock, requests = SpotlightRequests { context }
        let found = SpotlightIdentifier(recordId: AccountRecordId(rawValue: 77), peerId: context.peerId)
        XCTAssertTrue(lock.refusesChanges)
        lock.start(AppLock.Host(windows: { [] }, hideContent: { _ in }, erase: { false }))
        waitUntil("Without a passcode the app is open") { !lock.refusesChanges }
        let locks = DeliveredNotifications.locks
        lock.update { $0.isScreenLocked = true }
        XCTAssertTrue(lock.refusesChanges && DeliveredNotifications.locks == locks && !MediaPlaybackControlCenter.isLocked)
        lock.update { $0.isScreenLocked = false; $0.isPasscodeLocked = true }
        XCTAssertTrue(lock.refusesChanges && DeliveredNotifications.locks == locks + 1 && MediaPlaybackControlCenter.isLocked)
        requests.open(.open(id: found.stringValue, terms: []))
        var dropped: [String] = []
        func close(_ text: String) -> () -> Void { LoomToast.present(ToastRequest(text: text, closed: { dropped.append(text) }), for: window) ?? {} }
        close("Saved")()
        let copied = close("Copied"), paid = close("You paid")
        copied()
        XCTAssertTrue(context.sharedContext.switched.isEmpty && toasts.isEmpty && dropped == ["Saved", "Copied"])
        lock.update { $0.isPasscodeLocked = false }
        XCTAssertEqual(toasts + dropped, ["You paid", "Saved", "Copied"])
        paid()
        XCTAssertEqual(dropped, ["Saved", "Copied", "You paid"])
        XCTAssertFalse(lock.refusesChanges || MediaPlaybackControlCenter.isLocked)
        XCTAssertEqual(context.sharedContext.switched, [found.recordId])
    }

    func testTheLockScreenTakesTheShortcutsOfTheWindowAndLeavesItsOwnKeys() {
        let page = NSObject(), lock = NSObject()
        var pressed: [String] = []
        func press(_ key: KeyboardKey, _ modifiers: DesktopKeyModifiers = []) { window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, keyPress: key.rawValue, modifiers: modifiers, location: .zero)) }
        window.makeKeyAndOrderFront(nil)
        window.set(.Tab, .control, with: page, priority: .supreme) { _ in pressed.append("chats"); return .invoked }
        window.set(.Return, nil, with: page, priority: .modal) { _ in pressed.append("return"); return .invoked }
        AppLock.blockShortcuts(in: window, for: lock)
        press(.Tab, .control)
        press(.Return)
        XCTAssertEqual(pressed, ["return"])
        window.removeAllHandlers(for: lock)
        press(.Tab, .control)
        XCTAssertEqual(pressed, ["return", "chats"])
    }
}

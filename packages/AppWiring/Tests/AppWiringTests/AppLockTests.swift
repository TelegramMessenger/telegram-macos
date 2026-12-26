import Foundation
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import Strings
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import AppWiring

final class AppLockTests: WiringTestCase {
    func testNothingIsChangedBeforeTheLockIsKnownAndWhileItIsClosed() throws {
        let context = try account(), lock = context.sharedContext.lock, requests = SpotlightRequests { context }
        let found = SpotlightIdentifier(recordId: AccountRecordId(rawValue: 77), peerId: context.peerId)
        XCTAssertTrue(lock.refusesChanges)
        lock.start(AppLock.Host(windows: { [] }, hideContent: { _ in }, erase: { false }))
        waitUntil("Without a passcode the app is open") { !lock.refusesChanges }
        lock.update { $0.isScreenLocked = true }
        XCTAssertTrue(lock.refusesChanges)
        lock.update { $0.isScreenLocked = false; $0.isPasscodeLocked = true }
        XCTAssertTrue(lock.refusesChanges)
        requests.open(.open(id: found.stringValue, terms: []))
        XCTAssertEqual(context.sharedContext.switched, [])
        lock.update { $0.isPasscodeLocked = false }
        XCTAssertFalse(lock.refusesChanges)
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

    func testIdleTriggerRunsOnlyWithPasscodeTimeoutWhileUnlocked() {
        let timeout = ValuePromise<Int32?>(nil), locked = ValuePromise<Bool>(false), pipe = ValuePipe<Void>()
        var starts = 0, stops = 0, idle: TimeInterval = 10, results: [Bool] = []
        let signal = AppLock.idleTrigger(timeout: timeout.get(), isLocked: locked.get(), ticks: {
            starts += 1
            return pipe.signal() |> afterDisposed { stops += 1 }
        }, idleTime: { idle })
        let token = signal.start(next: { results.append($0) })
        defer { token.dispose() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(starts, 0)
        timeout.set(30)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(starts, 1)
        pipe.putNext(())
        idle = 35
        pipe.putNext(())
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(results, [false, true])
        locked.set(true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(stops, 1)
        locked.set(false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(starts, 2)
        timeout.set(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(stops, 2)
    }

    func testRenderingVisibilityTracksHideUnhideAndOcclusion() {
        let center = NotificationCenter(), changed = Notification.Name("test.rendering.visibility")
        var visible = true, states: [Bool] = []
        do {
            let observer = RenderingVisibility(center: center, names: [changed], isRunning: true, isVisible: { visible }, apply: { states.append($0) })
            XCTAssertEqual(states, [true])
            visible = false
            center.post(name: changed, object: nil)
            visible = true
            center.post(name: changed, object: nil)
            XCTAssertEqual(states, [true, false, true])
            withExtendedLifetime(observer) {}
        }
        visible = false
        center.post(name: changed, object: nil)
        XCTAssertEqual(states, [true, false, true])
    }
}

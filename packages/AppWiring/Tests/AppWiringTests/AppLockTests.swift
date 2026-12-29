import Foundation
import InputDataUI
import PlatformServices
import PlatformTestSupport
import Strings
import SwiftSignalKit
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

    func testIdleTriggerRunsOnlyWithPasscodeTimeoutWhileUnlocked() {
        let timeout = ValuePromise<Int32?>(nil), locked = ValuePromise<Bool>(false), pipe = ValuePipe<Void>()
        var starts = 0, stops = 0, now = (idle: 10.0, awake: 100.0, withSleep: 100.0), results: [Bool] = []
        let signal = AppLock.idleTrigger(timeout: timeout.get(), isLocked: locked.get(), ticks: {
            starts += 1
            return pipe.signal() |> afterDisposed { stops += 1 }
        }, now: { now })
        let token = signal.start(next: { results.append($0) })
        defer { token.dispose() }
        func check(starts expectedStarts: Int, stops expectedStops: Int, results expected: [Bool] = [], after change: () -> Void = {}) {
            change()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            XCTAssertEqual([starts, stops], [expectedStarts, expectedStops])
            XCTAssertEqual(results, expected)
            results = []
        }
        check(starts: 0, stops: 0)
        check(starts: 1, stops: 0) { timeout.set(30) }
        check(starts: 1, stops: 0, results: [false, true]) {
            pipe.putNext(())
            now.idle = 35
            pipe.putNext(())
        }
        check(starts: 1, stops: 1) { locked.set(true) }
        now = (0, 101, 200)
        check(starts: 2, stops: 1, results: [false]) {
            locked.set(false)
            pipe.putNext(())
        }
        check(starts: 2, stops: 1, results: [true]) {
            now = (0, 102, 300)
            pipe.putNext(())
        }
        check(starts: 2, stops: 2) { timeout.set(nil) }
        check(starts: 2, stops: 2) {
            now = (0, 103, 900)
            pipe.putNext(())
        }
    }

    func testTheAbsenceIsMeasuredAsTheComputerFallsAsleepAndWakes() {
        let workspace = SleepWorkspace()
        install(Platform.headless(workspace: workspace))
        var ticks = 0
        let token = AppLock.ticks().start(next: { ticks += 1 })
        workspace.fire(.willSleep)
        XCTAssertEqual(ticks, 1)
        workspace.fire(.didWake)
        XCTAssertEqual(ticks, 2)
        token.dispose()
        XCTAssertEqual(workspace.count(.willSleep) + workspace.count(.didWake), 0)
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

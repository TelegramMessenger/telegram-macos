import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsInputTests: XCTestCase {
    private final class FakeWindow: PlatformWindow {
        let frame = CGRect.zero
        let isKeyWindow = true
        let canBecomeKey = true
        let windowNumber = 7
        let backingScaleFactor: CGFloat = 2
        let visibleScreenFrame: CGRect? = CGRect(x: 0, y: 0, width: 100, height: 100)
        let contentHost: PlatformHost? = nil
        let pointerLocation: CGPoint = .zero
        let isExposed = true
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { true }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? { nil }
    }

    private final class FakeHost: WindowsInputHost {
        var currentEvent: WindowsInputEvent?
        var mouseLocation: CGPoint = .zero
        var pressedMouseButtons: Int = 0
        var keyboardLanguages: [String] = []
        var keyboardLanguage: String?
        var keyboardSelectionDidChange = Notification.Name("WindowsInputTests.keyboardSelectionDidChange")
        var idleTime: TimeInterval = 0
        var posted: [(event: WindowsInputEvent, atStart: Bool)] = []

        func postEvent(_ event: WindowsInputEvent, atStart: Bool) {
            posted.append((event, atStart))
        }
    }

    private let keyDown: UInt64 = 1 << 0
    private let mouseDown: UInt64 = 1 << 1

    func testModifierMapping() {
        XCTAssertEqual(WindowsKeyModifiers.shift.platformFlags, .shift)
        XCTAssertEqual(WindowsKeyModifiers.control.platformFlags, .control)
        XCTAssertEqual(WindowsKeyModifiers.alt.platformFlags, .option)
        XCTAssertEqual(WindowsKeyModifiers.windows.platformFlags, .command)
        XCTAssertEqual(WindowsKeyModifiers.extended.platformFlags, [])
        XCTAssertEqual([.shift, .control] as WindowsKeyModifiers, [.shift, .control])
        let combined: WindowsKeyModifiers = [.shift, .alt]
        XCTAssertEqual(combined.platformFlags, [.shift, .option])
    }

    func testEventNormalizesCoordinatesAndButtonCount() {
        let event = WindowsInputEvent(typeMask: keyDown, location: CGPoint(x: Double.nan, y: -Double.infinity), buttonCount: -3)
        XCTAssertEqual(event.locationInWindow, .zero)
        XCTAssertEqual(event.buttonCount, 0)

        let valid = WindowsInputEvent(typeMask: keyDown, location: CGPoint(x: 5, y: 7), buttonCount: 2)
        XCTAssertEqual(valid.locationInWindow, CGPoint(x: 5, y: 7))
        XCTAssertEqual(valid.buttonCount, 2)
    }

    func testEventCopyRewritesOnlyGivenFields() {
        let original = WindowsInputEvent(typeMask: keyDown, keyCode: 13, modifiers: .shift, location: CGPoint(x: 1, y: 2), buttonCount: 1)
        let copy = original.copy(keyCode: 27)
        XCTAssertEqual(copy.keyCode, 27)
        XCTAssertEqual(copy.typeMask, keyDown)
        XCTAssertEqual(copy.windowsModifiers, .shift)
        XCTAssertEqual(copy.location, CGPoint(x: 1, y: 2))
        XCTAssertEqual(copy.buttonCount, 1)
    }

    func testEventCarriesPlatformMetadata() {
        let window = FakeWindow()
        let event = WindowsInputEvent(typeMask: keyDown, kind: .keyDown, timestamp: 12.5, hostWindow: window, clickCount: -1, stage: -2, isARepeat: true, characters: "\r", charactersIgnoringModifiers: "\r", scrollingDeltaX: .nan, scrollingDeltaY: 2.5, hasPreciseScrollingDeltas: true, keyCode: 28, keyPress: 0x24, modifiers: .control, location: CGPoint(x: 3, y: 4), buttonCount: 1, scrollPhase: .began, momentumScrollPhase: .ended, deltaX: .infinity, deltaY: -4)
        XCTAssertEqual(event.kind, .keyDown)
        XCTAssertEqual(event.timestamp, 12.5)
        XCTAssertTrue(event.hostWindow === window)
        XCTAssertEqual(event.clickCount, 0)
        XCTAssertEqual(event.stage, 0)
        XCTAssertTrue(event.isARepeat)
        XCTAssertEqual(event.characters, "\r")
        XCTAssertEqual(event.scrollingDeltaX, 0)
        XCTAssertEqual(event.scrollingDeltaY, 2.5)
        XCTAssertTrue(event.hasPreciseScrollingDeltas)
        XCTAssertEqual(event.keyPress, 0x24)
        XCTAssertEqual(event.modifiers, .control)
        XCTAssertEqual(event.scrollPhase, .began)
        XCTAssertEqual(event.momentumScrollPhase, .ended)
        XCTAssertEqual(event.deltaX, 0)
        XCTAssertEqual(event.deltaY, -4)
    }

    func testKindMasksUseThePortableEventBitLayout() {
        XCTAssertEqual(WindowsInputEvent.mask(for: .mouseDown), 1 << 1)
        XCTAssertEqual(WindowsInputEvent.mask(for: .keyDown), 1 << 10)
        XCTAssertEqual(WindowsInputEvent.mask(for: .scroll), 1 << 22)
        XCTAssertEqual(WindowsInputEvent.mask(for: .otherMouseDragged), 1 << 27)
        XCTAssertEqual(WindowsInputEvent.mask(for: .pressure), 1 << 34)
        XCTAssertEqual(WindowsInputEvent.mask(for: .other), 0)
    }

    func testKeyboardAndIdlePropertiesForwardToHost() {
        let host = FakeHost()
        let input = WindowsInput(host: host)
        host.keyboardLanguages = ["en", "ru"]
        host.keyboardLanguage = "ru"
        host.idleTime = 4.5
        XCTAssertEqual(input.keyboardLanguages, ["en", "ru"])
        XCTAssertEqual(input.keyboardLanguage, "ru")
        XCTAssertEqual(input.keyboardSelectionDidChange, host.keyboardSelectionDidChange)
        XCTAssertEqual(input.idleTime, 4.5)
        host.idleTime = .nan
        XCTAssertEqual(input.idleTime, 0)
    }

    func testPointerEventCarriesKindWindowAndPortableMask() {
        let input = WindowsInput(host: FakeHost())
        let window = FakeWindow()
        let event = input.pointerEvent(.mouseDown, at: CGPoint(x: 9, y: 10), in: window) as? WindowsInputEvent
        XCTAssertEqual(event?.kind, .mouseDown)
        XCTAssertEqual(event?.typeMask, WindowsInputEvent.mask(for: .mouseDown))
        XCTAssertTrue(event?.hostWindow === window)
        XCTAssertEqual(event?.locationInWindow, CGPoint(x: 9, y: 10))
        XCTAssertEqual(event?.clickCount, 1)
        XCTAssertEqual(event?.timestamp.isFinite, true)
    }

    func testCurrentEventAndPostEventForwardToHost() {
        let host = FakeHost()
        let input = WindowsInput(host: host)
        XCTAssertNil(input.currentEvent)

        let event = WindowsInputEvent(typeMask: keyDown, location: .zero)
        host.currentEvent = event
        XCTAssertTrue(input.currentEvent === event)

        input.postEvent(event, atStart: true)
        XCTAssertEqual(host.posted.count, 1)
        XCTAssertTrue(host.posted[0].event === event)
        XCTAssertTrue(host.posted[0].atStart)
    }

    func testMouseLocationAndButtonCountAreNormalized() {
        let host = FakeHost()
        let input = WindowsInput(host: host)
        host.mouseLocation = CGPoint(x: Double.infinity, y: 10)
        host.pressedMouseButtons = -1
        XCTAssertEqual(input.mouseLocation, CGPoint(x: 0, y: 10))
        XCTAssertEqual(input.pressedMouseButtons, 0)

        host.pressedMouseButtons = 3
        XCTAssertEqual(input.pressedMouseButtons, 3)
    }

    func testZeroMaskMonitorsAreRejected() {
        let input = WindowsInput(host: FakeHost())
        XCTAssertNil(input.monitorLocal(mask: 0) { $0 })
        XCTAssertNil(input.monitorGlobal(mask: 0) { _ in })
        XCTAssertEqual(input.localMonitorCount, 0)
        XCTAssertEqual(input.globalMonitorCount, 0)
    }

    func testLocalMonitorInterceptsMatchingEvents() {
        let input = WindowsInput(host: FakeHost())
        var seen: [UInt64] = []
        let observation = input.monitorLocal(mask: keyDown) { event in
            seen.append((event as? WindowsInputEvent)?.typeMask ?? 0)
            return event
        }
        XCTAssertNotNil(observation)

        let key = WindowsInputEvent(typeMask: keyDown, location: .zero)
        XCTAssertTrue(input.dispatchLocal(key) === key)
        XCTAssertEqual(seen, [keyDown])

        let mouse = WindowsInputEvent(typeMask: mouseDown, location: .zero)
        XCTAssertTrue(input.dispatchLocal(mouse) === mouse)
        XCTAssertEqual(seen, [keyDown])
        withExtendedLifetime(observation) {}
    }

    func testRewrittenKeyReleaseIsNotDeliveredToKeyDownMonitors() {
        let input = WindowsInput(host: FakeHost())
        let press = WindowsInputEvent.mask(for: .keyDown)
        let release = WindowsInputEvent.mask(for: .keyUp)
        let rewrite = input.monitorLocal(mask: press) { ($0 as? WindowsInputEvent)?.copy(kind: .keyUp) }
        var deliveries: [String] = []
        let shortcut = input.monitorLocal(mask: press) { deliveries.append("shortcut"); return $0 }
        let keyUp = input.monitorLocal(mask: release) { deliveries.append("release"); return $0 }

        let original = WindowsInputEvent(typeMask: press, kind: .keyDown, location: .zero)
        let result = input.dispatchLocal(original)
        XCTAssertEqual(deliveries, ["release"])
        XCTAssertEqual(result?.kind, .keyUp)
        XCTAssertEqual(result?.typeMask, release)
        XCTAssertEqual(original.copy(typeMask: 1 << 60, kind: .keyUp).typeMask, 1 << 60)
        withExtendedLifetime((rewrite, shortcut, keyUp)) {}
    }

    func testLocalMonitorRewriteChainsInOrder() {
        let input = WindowsInput(host: FakeHost())
        let first = input.monitorLocal(mask: keyDown) { event in
            (event as? WindowsInputEvent)?.copy(keyCode: 1)
        }
        let second = input.monitorLocal(mask: keyDown) { event in
            (event as? WindowsInputEvent)?.copy(keyCode: (event as? WindowsInputEvent)?.keyCode == 1 ? 2 : 99)
        }
        let result = input.dispatchLocal(WindowsInputEvent(typeMask: keyDown, keyCode: 0, location: .zero))
        XCTAssertEqual(result?.keyCode, 2)
        withExtendedLifetime((first, second)) {}
    }

    func testLocalMonitorSwallowingStopsTheChain() {
        let input = WindowsInput(host: FakeHost())
        var secondRan = false
        let first = input.monitorLocal(mask: keyDown) { _ in nil }
        let second = input.monitorLocal(mask: keyDown) { event -> PlatformInputEvent? in
            secondRan = true
            return event
        }
        XCTAssertNil(input.dispatchLocal(WindowsInputEvent(typeMask: keyDown, location: .zero)))
        XCTAssertFalse(secondRan)
        withExtendedLifetime((first, second)) {}
    }

    func testLocalMonitorCancellationStopsInterception() {
        let input = WindowsInput(host: FakeHost())
        var count = 0
        let observation = input.monitorLocal(mask: keyDown) { event -> PlatformInputEvent? in
            count += 1
            return event
        }
        XCTAssertEqual(input.localMonitorCount, 1)
        observation?.cancel()
        XCTAssertEqual(input.localMonitorCount, 0)

        let event = WindowsInputEvent(typeMask: keyDown, location: .zero)
        XCTAssertTrue(input.dispatchLocal(event) === event)
        XCTAssertEqual(count, 0)

        observation?.cancel()
        XCTAssertEqual(input.localMonitorCount, 0)
    }

    func testGlobalMonitorFanOutByMaskAndCancellation() {
        let input = WindowsInput(host: FakeHost())
        var keys = 0
        var mice = 0
        let keyObservation = input.monitorGlobal(mask: keyDown) { _ in keys += 1 }
        let mouseObservation = input.monitorGlobal(mask: mouseDown) { _ in mice += 1 }

        input.dispatchGlobal(WindowsInputEvent(typeMask: keyDown, location: .zero))
        XCTAssertEqual(keys, 1)
        XCTAssertEqual(mice, 0)

        input.dispatchGlobal(WindowsInputEvent(typeMask: mouseDown, location: .zero))
        XCTAssertEqual((keys, mice).0, 1)
        XCTAssertEqual(mice, 1)

        keyObservation?.cancel()
        input.dispatchGlobal(WindowsInputEvent(typeMask: keyDown, location: .zero))
        XCTAssertEqual(keys, 1)
        XCTAssertEqual(input.globalMonitorCount, 1)
        withExtendedLifetime(mouseObservation) {}
    }

    func testCancellingLocalMonitorCanReleaseGlobalMonitor() {
        let input = WindowsInput(host: FakeHost())
        let local = input.monitorLocal(mask: keyDown) { [global = input.monitorGlobal(mask: keyDown) { _ in }] event in
            global?.cancel()
            return event
        }
        XCTAssertEqual(input.localMonitorCount, 1)
        XCTAssertEqual(input.globalMonitorCount, 1)
        let cancelled = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            local?.cancel()
            cancelled.signal()
        }
        guard cancelled.wait(timeout: .now() + 2) == .success else { return XCTFail("Nested monitor cancellation blocked") }
        XCTAssertEqual(input.localMonitorCount, 0)
        XCTAssertEqual(input.globalMonitorCount, 0)
    }

    func testMonitorIDsDoNotCollideAcrossLocalAndGlobal() {
        let input = WindowsInput(host: FakeHost())
        let local = input.monitorLocal(mask: keyDown) { $0 }
        let global = input.monitorGlobal(mask: keyDown) { _ in }
        XCTAssertEqual(input.localMonitorCount, 1)
        XCTAssertEqual(input.globalMonitorCount, 1)
        local?.cancel()
        XCTAssertEqual(input.localMonitorCount, 0)
        XCTAssertEqual(input.globalMonitorCount, 1)
        withExtendedLifetime(global) {}
    }
}

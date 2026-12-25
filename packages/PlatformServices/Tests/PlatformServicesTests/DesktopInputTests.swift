import Foundation
import PlatformServices
import XCTest

final class DesktopInputTests: XCTestCase {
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

    private final class FakeHost: DesktopInputHost {
        var currentEvent: DesktopInputEvent?
        var mouseLocation: CGPoint = .zero
        var pressedMouseButtons: Int = 0
        var keyboardLanguages: [String] = []
        var keyboardLanguage: String?
        var keyboardSelectionDidChange = Notification.Name("DesktopInputTests.keyboardSelectionDidChange")
        var idleTime: TimeInterval = 0
        var posted: [(event: DesktopInputEvent, atStart: Bool)] = []

        func postEvent(_ event: DesktopInputEvent, atStart: Bool) {
            posted.append((event, atStart))
        }
    }

    private let keyDown: UInt64 = 1 << 0
    private let mouseDown: UInt64 = 1 << 1

    func testModifierMapping() {
        XCTAssertEqual(DesktopKeyModifiers.shift.platformFlags, .shift)
        XCTAssertEqual(DesktopKeyModifiers.control.platformFlags, .control)
        XCTAssertEqual(DesktopKeyModifiers.alt.platformFlags, .option)
        XCTAssertEqual(DesktopKeyModifiers.meta.platformFlags, .command)
        XCTAssertEqual(DesktopKeyModifiers.extended.platformFlags, [])
        XCTAssertEqual([.shift, .control] as DesktopKeyModifiers, [.shift, .control])
        let combined: DesktopKeyModifiers = [.shift, .alt]
        XCTAssertEqual(combined.platformFlags, [.shift, .option])
    }

    func testGlobalShortcutsNeedAMonitor() {
        final class Monitor: DesktopShortcutMonitor {
            var handlers: [(PlatformShortcutEvent) -> Void] = []
            func monitorShortcuts(_ handler: @escaping (PlatformShortcutEvent) -> Void) -> PlatformObservation? {
                handlers.append(handler)
                return PlatformBlockObservation {}
            }
        }
        let plain: PlatformInput = DesktopInput(host: FakeHost())
        XCTAssertFalse(plain.hasMonitoringPermission)
        XCTAssertNil(plain.monitorGlobalShortcuts { _ in })
        let monitor = Monitor()
        let input: PlatformInput = DesktopInput(host: FakeHost(), shortcuts: monitor)
        XCTAssertTrue(input.hasMonitoringPermission)
        var events: [PlatformShortcutEvent] = []
        XCTAssertNotNil(input.monitorGlobalShortcuts { events.append($0) })
        monitor.handlers.first?(.interrupted)
        XCTAssertEqual(events, [.interrupted])
    }

    func testTypingLanguagesAreTheKeyboardLanguagesUnlessAPlatformKnowsBetter() {
        let host = FakeHost()
        host.keyboardLanguages = ["en", "ru"]
        let input: PlatformInput = DesktopInput(host: host)
        XCTAssertEqual(input.typingLanguages, ["en", "ru"])
    }

    func testTheKeyboardLocaleHasTheRegionOfTheSystem() {
        let host = FakeHost()
        host.keyboardLanguage = "ru"
        let input: PlatformInput = DesktopInput(host: host)
        XCTAssertEqual(input.keyboardLocale, SystemLanguage.formats.regionCode.map { "ru-" + $0 } ?? "ru")
        host.keyboardLanguage = nil
        XCTAssertEqual(input.keyboardLocale, "Unknown")
    }

    func testEventNormalizesCoordinatesAndButtonCount() {
        let event = DesktopInputEvent(typeMask: keyDown, location: CGPoint(x: Double.nan, y: -Double.infinity), buttonCount: -3)
        XCTAssertEqual(event.locationInWindow, .zero)
        XCTAssertEqual(event.buttonCount, 0)

        let valid = DesktopInputEvent(typeMask: keyDown, location: CGPoint(x: 5, y: 7), buttonCount: 2)
        XCTAssertEqual(valid.locationInWindow, CGPoint(x: 5, y: 7))
        XCTAssertEqual(valid.buttonCount, 2)
    }

    func testEventCopyRewritesOnlyGivenFields() {
        let original = DesktopInputEvent(typeMask: keyDown, keyCode: 13, modifiers: .shift, location: CGPoint(x: 1, y: 2), buttonCount: 1)
        let copy = original.copy(keyCode: 27)
        XCTAssertEqual(copy.keyCode, 27)
        XCTAssertEqual(copy.typeMask, keyDown)
        XCTAssertEqual(copy.keyModifiers, .shift)
        XCTAssertEqual(copy.location, CGPoint(x: 1, y: 2))
        XCTAssertEqual(copy.buttonCount, 1)
    }

    func testEventCopyRemovesOnlyRequestedPlatformModifiers() {
        let window = FakeWindow()
        let original = DesktopInputEvent(typeMask: keyDown, kind: .mouseDown, timestamp: 12.5, hostWindow: window, clickCount: 2, stage: 3, characters: "x", charactersIgnoringModifiers: "x", scrollingDeltaX: 4, scrollingDeltaY: 5, hasPreciseScrollingDeltas: true, keyCode: 13, keyPress: 7, modifiers: [.shift, .control, .alt, .meta, .extended], location: CGPoint(x: 1, y: 2), buttonCount: 1, scrollPhase: .began, momentumScrollPhase: .active, deltaX: 8, deltaY: 9)
        let copied = original.removingModifiers([.control, .command]) as? DesktopInputEvent
        XCTAssertEqual(copied?.keyModifiers, [.shift, .alt, .extended])
        XCTAssertEqual(copied?.modifiers, [.shift, .option])
        XCTAssertEqual(copied?.kind, .mouseDown)
        XCTAssertEqual(copied?.timestamp, 12.5)
        XCTAssertTrue(copied?.hostWindow === window)
        XCTAssertEqual(copied?.clickCount, 2)
        XCTAssertEqual(copied?.stage, 3)
        XCTAssertEqual(copied?.characters, "x")
        XCTAssertEqual(copied?.scrollingDeltaX, 4)
        XCTAssertEqual(copied?.scrollingDeltaY, 5)
        XCTAssertEqual(copied?.hasPreciseScrollingDeltas, true)
        XCTAssertEqual(copied?.keyCode, 13)
        XCTAssertEqual(copied?.keyPress, 7)
        XCTAssertEqual(copied?.locationInWindow, CGPoint(x: 1, y: 2))
        XCTAssertEqual(copied?.buttonCount, 1)
        XCTAssertEqual(copied?.scrollPhase, .began)
        XCTAssertEqual(copied?.momentumScrollPhase, .active)
        XCTAssertEqual(copied?.deltaX, 8)
        XCTAssertEqual(copied?.deltaY, 9)
    }

    func testEventCarriesPlatformMetadata() {
        let window = FakeWindow()
        let event = DesktopInputEvent(typeMask: keyDown, kind: .keyDown, timestamp: 12.5, hostWindow: window, clickCount: -1, stage: -2, isARepeat: true, characters: "\r", charactersIgnoringModifiers: "\r", scrollingDeltaX: .nan, scrollingDeltaY: 2.5, hasPreciseScrollingDeltas: true, keyCode: 28, keyPress: 0x24, modifiers: .control, location: CGPoint(x: 3, y: 4), buttonCount: 1, scrollPhase: .began, momentumScrollPhase: .ended, deltaX: .infinity, deltaY: -4)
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
        XCTAssertEqual(DesktopInputEvent.mask(for: .mouseDown), 1 << 1)
        XCTAssertEqual(DesktopInputEvent.mask(for: .keyDown), 1 << 10)
        XCTAssertEqual(DesktopInputEvent.mask(for: .scroll), 1 << 22)
        XCTAssertEqual(DesktopInputEvent.mask(for: .otherMouseDragged), 1 << 27)
        XCTAssertEqual(DesktopInputEvent.mask(for: .pressure), 1 << 34)
        XCTAssertEqual(DesktopInputEvent.mask(for: .other), 0)
    }

    func testMonitorsOfSeveralKindsSeeOnlyThoseKinds() {
        let input = DesktopInput(host: FakeHost())
        var local: [PlatformEventKind] = [], global: [PlatformEventKind] = []
        let monitors = [input.monitorLocal([.keyDown, .scroll]) { local.append($0.kind); return $0 }, input.monitorGlobal([.mouseDown]) { global.append($0.kind) }]
        for kind in [PlatformEventKind.keyDown, .mouseDown, .scroll, .keyUp] {
            let event = DesktopInputEvent(typeMask: kind.mask, kind: kind, location: .zero)
            _ = input.dispatchLocal(event)
            input.dispatchGlobal(event)
        }
        XCTAssertEqual(local, [.keyDown, .scroll])
        XCTAssertEqual(global, [.mouseDown])
        XCTAssertNil(input.monitorLocal([]) { $0 })
        withExtendedLifetime(monitors) {}
    }

    func testKeyboardAndIdlePropertiesForwardToHost() {
        let host = FakeHost()
        let input = DesktopInput(host: host)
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
        let input = DesktopInput(host: FakeHost())
        let window = FakeWindow()
        let event = input.pointerEvent(.mouseDown, at: CGPoint(x: 9, y: 10), in: window) as? DesktopInputEvent
        XCTAssertEqual(event?.kind, .mouseDown)
        XCTAssertEqual(event?.typeMask, DesktopInputEvent.mask(for: .mouseDown))
        XCTAssertTrue(event?.hostWindow === window)
        XCTAssertEqual(event?.locationInWindow, CGPoint(x: 9, y: 10))
        XCTAssertEqual(event?.clickCount, 1)
        XCTAssertEqual(event?.timestamp.isFinite, true)
    }

    func testCurrentEventAndPostEventForwardToHost() {
        let host = FakeHost()
        let input = DesktopInput(host: host)
        XCTAssertNil(input.currentEvent)

        let event = DesktopInputEvent(typeMask: keyDown, location: .zero)
        host.currentEvent = event
        XCTAssertTrue(input.currentEvent === event)

        input.postEvent(event, atStart: true)
        XCTAssertEqual(host.posted.count, 1)
        XCTAssertTrue(host.posted[0].event === event)
        XCTAssertTrue(host.posted[0].atStart)
    }

    func testMouseLocationAndButtonCountAreNormalized() {
        let host = FakeHost()
        let input = DesktopInput(host: host)
        host.mouseLocation = CGPoint(x: Double.infinity, y: 10)
        host.pressedMouseButtons = -1
        XCTAssertEqual(input.mouseLocation, CGPoint(x: 0, y: 10))
        XCTAssertEqual(input.pressedMouseButtons, 0)

        host.pressedMouseButtons = 3
        XCTAssertEqual(input.pressedMouseButtons, 3)
    }

    func testZeroMaskMonitorsAreRejected() {
        let input = DesktopInput(host: FakeHost())
        XCTAssertNil(input.monitorLocal(mask: 0) { $0 })
        XCTAssertNil(input.monitorGlobal(mask: 0) { _ in })
        XCTAssertEqual(input.localMonitorCount, 0)
        XCTAssertEqual(input.globalMonitorCount, 0)
    }

    func testLocalMonitorInterceptsMatchingEvents() {
        let input = DesktopInput(host: FakeHost())
        var seen: [UInt64] = []
        let observation = input.monitorLocal(mask: keyDown) { event in
            seen.append((event as? DesktopInputEvent)?.typeMask ?? 0)
            return event
        }
        XCTAssertNotNil(observation)

        let key = DesktopInputEvent(typeMask: keyDown, location: .zero)
        XCTAssertTrue(input.dispatchLocal(key) === key)
        XCTAssertEqual(seen, [keyDown])

        let mouse = DesktopInputEvent(typeMask: mouseDown, location: .zero)
        XCTAssertTrue(input.dispatchLocal(mouse) === mouse)
        XCTAssertEqual(seen, [keyDown])
        withExtendedLifetime(observation) {}
    }

    func testLocalMonitorRewriteChainsInOrder() {
        let input = DesktopInput(host: FakeHost())
        let first = input.monitorLocal(mask: keyDown) { event in
            (event as? DesktopInputEvent)?.copy(keyCode: 1)
        }
        let second = input.monitorLocal(mask: keyDown) { event in
            (event as? DesktopInputEvent)?.copy(keyCode: (event as? DesktopInputEvent)?.keyCode == 1 ? 2 : 99)
        }
        let result = input.dispatchLocal(DesktopInputEvent(typeMask: keyDown, keyCode: 0, location: .zero))
        XCTAssertEqual(result?.keyCode, 2)
        withExtendedLifetime((first, second)) {}
    }

    func testLocalMonitorSwallowingStopsTheChain() {
        let input = DesktopInput(host: FakeHost())
        var secondRan = false
        let first = input.monitorLocal(mask: keyDown) { _ in nil }
        let second = input.monitorLocal(mask: keyDown) { event -> PlatformInputEvent? in
            secondRan = true
            return event
        }
        XCTAssertNil(input.dispatchLocal(DesktopInputEvent(typeMask: keyDown, location: .zero)))
        XCTAssertFalse(secondRan)
        withExtendedLifetime((first, second)) {}
    }

    func testLocalMonitorCancellationStopsInterception() {
        let input = DesktopInput(host: FakeHost())
        var count = 0
        let observation = input.monitorLocal(mask: keyDown) { event -> PlatformInputEvent? in
            count += 1
            return event
        }
        XCTAssertEqual(input.localMonitorCount, 1)
        observation?.cancel()
        XCTAssertEqual(input.localMonitorCount, 0)

        let event = DesktopInputEvent(typeMask: keyDown, location: .zero)
        XCTAssertTrue(input.dispatchLocal(event) === event)
        XCTAssertEqual(count, 0)

        observation?.cancel()
        XCTAssertEqual(input.localMonitorCount, 0)
    }

    func testGlobalMonitorFanOutByMaskAndCancellation() {
        let input = DesktopInput(host: FakeHost())
        var keys = 0
        var mice = 0
        let keyObservation = input.monitorGlobal(mask: keyDown) { _ in keys += 1 }
        let mouseObservation = input.monitorGlobal(mask: mouseDown) { _ in mice += 1 }

        input.dispatchGlobal(DesktopInputEvent(typeMask: keyDown, location: .zero))
        XCTAssertEqual(keys, 1)
        XCTAssertEqual(mice, 0)

        input.dispatchGlobal(DesktopInputEvent(typeMask: mouseDown, location: .zero))
        XCTAssertEqual((keys, mice).0, 1)
        XCTAssertEqual(mice, 1)

        keyObservation?.cancel()
        input.dispatchGlobal(DesktopInputEvent(typeMask: keyDown, location: .zero))
        XCTAssertEqual(keys, 1)
        XCTAssertEqual(input.globalMonitorCount, 1)
        withExtendedLifetime(mouseObservation) {}
    }

    func testCancellingLocalMonitorCanReleaseGlobalMonitor() {
        let input = DesktopInput(host: FakeHost())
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
        let input = DesktopInput(host: FakeHost())
        let local = input.monitorLocal(mask: keyDown) { $0 }
        let global = input.monitorGlobal(mask: keyDown) { _ in }
        XCTAssertEqual(input.localMonitorCount, 1)
        XCTAssertEqual(input.globalMonitorCount, 1)
        local?.cancel()
        XCTAssertEqual(input.localMonitorCount, 0)
        XCTAssertEqual(input.globalMonitorCount, 1)
        withExtendedLifetime(global) {}
    }

    private func event(_ kind: PlatformEventKind, secondsAgo: TimeInterval = 0) -> DesktopInputEvent {
        DesktopInputEvent(typeMask: DesktopInputEvent.mask(for: kind), kind: kind, timestamp: PlatformClock.now - secondsAgo, location: .zero)
    }

    func testClicksAndKeysFromHardwareResetTheirIdleTime() {
        for kind: PlatformEventKind in [.mouseUp, .rightMouseUp, .otherMouseUp, .keyDown] {
            let input = DesktopInput(host: FakeHost())
            XCTAssertEqual(input.hardwareClickOrKeyIdleTime, .infinity)
            _ = input.dispatchLocal(event(kind, secondsAgo: 40), isHardware: true)
            XCTAssertEqual(input.hardwareClickOrKeyIdleTime, 40, accuracy: 10)
            _ = input.dispatchLocal(event(kind), isHardware: true)
            XCTAssertEqual(input.hardwareClickOrKeyIdleTime, 0, accuracy: 10)
        }
    }

    func testEventsMadeBySoftwareAreNotHardwareInput() {
        let input = DesktopInput(host: FakeHost())
        _ = input.dispatchLocal(event(.mouseUp))
        _ = input.dispatchLocal(event(.keyDown))
        input.postEvent(event(.mouseUp), atStart: false)
        input.dispatchGlobal(event(.mouseUp))
        XCTAssertEqual(input.hardwareClickOrKeyIdleTime, .infinity)
    }

    func testMovingAndScrollingAreNotClicks() {
        let input = DesktopInput(host: FakeHost())
        for kind: PlatformEventKind in [.mouseMoved, .mouseDown, .mouseDragged, .scroll, .keyUp, .modifiersChanged, .other] {
            _ = input.dispatchLocal(event(kind), isHardware: true)
        }
        XCTAssertEqual(input.hardwareClickOrKeyIdleTime, .infinity)
    }

    func testOldAndFutureTimestampsDoNotMoveTheClickTime() {
        let input = DesktopInput(host: FakeHost())
        _ = input.dispatchLocal(event(.mouseUp, secondsAgo: -1000), isHardware: true)
        XCTAssertEqual(input.hardwareClickOrKeyIdleTime, 0, accuracy: 10)
        _ = input.dispatchLocal(event(.mouseUp, secondsAgo: 90), isHardware: true)
        XCTAssertEqual(input.hardwareClickOrKeyIdleTime, 0, accuracy: 10)
    }

    func testAMonitorThatConsumesTheClickDoesNotHideIt() {
        let input = DesktopInput(host: FakeHost())
        var idle = TimeInterval.infinity
        let observation = input.monitorLocal(mask: DesktopInputEvent.mask(for: .mouseUp)) { _ in
            idle = input.hardwareClickOrKeyIdleTime
            return nil
        }
        XCTAssertNil(input.dispatchLocal(event(.mouseUp), isHardware: true))
        XCTAssertEqual(idle, 0, accuracy: 10)
        withExtendedLifetime(observation) {}
    }
}

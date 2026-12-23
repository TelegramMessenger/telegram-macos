import Foundation
import PlatformServices
import XCTest

final class DesktopLocalShortcutsTests: XCTestCase {
    private final class Host: DesktopInputHost {
        let currentEvent: DesktopInputEvent? = nil
        let mouseLocation = CGPoint.zero
        let pressedMouseButtons = 0
        let keyboardLanguages: [String] = []
        let keyboardLanguage: String? = nil
        let keyboardSelectionDidChange = Notification.Name("DesktopLocalShortcutsTests.selection")
        let idleTime: TimeInterval = 0
        func postEvent(_ event: DesktopInputEvent, atStart: Bool) {}
    }

    private final class Window: PlatformWindow {
        let frame = CGRect.zero
        let isKeyWindow = true
        let canBecomeKey = true
        let windowNumber = 7
        let backingScaleFactor: CGFloat = 1
        let visibleScreenFrame: CGRect? = nil
        let contentHost: PlatformHost? = nil
        let pointerLocation = CGPoint.zero
        let isExposed = true
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { false }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? { nil }
    }

    private let input = DesktopInput(host: Host())
    private let window = Window()
    private var received: [PlatformShortcutEvent] = []
    private var windows: [Int] = []
    private var observation: PlatformObservation?

    override func setUp() {
        super.setUp()
        observation = input.monitorLocalShortcuts { [weak self] in
            self?.received.append($0)
            self?.windows.append($1)
        }
    }

    private func send(_ kind: PlatformEventKind, key: UInt16? = nil, button: Int = 0, _ modifiers: DesktopKeyModifiers = [], isRepeat: Bool = false, inWindow: Bool = true) {
        let event = DesktopInputEvent(typeMask: DesktopInputEvent.mask(for: kind), kind: kind, hostWindow: inWindow ? window : nil, isARepeat: isRepeat,
                                      keyPress: key, modifiers: modifiers, location: .zero, buttonNumber: button)
        XCTAssertTrue(input.dispatchLocal(event) === event)
    }

    private let shift = PlatformModifierFlags.shift.rawValue
    private let control = PlatformModifierFlags.control.rawValue

    func testSpaceIsHeardWithItsWindow() {
        send(.keyDown, key: 49)
        send(.keyDown, key: 49, isRepeat: true)
        send(.keyUp, key: 49, inWindow: false)
        XCTAssertEqual(received, [.keyDown(49, isRepeat: false), .keyDown(49, isRepeat: true), .keyUp(49)])
        XCTAssertEqual(windows, [7, 7, 0])
    }

    func testMouseButtonsKeepTheirNumbers() {
        send(.otherMouseDown, button: 2)
        send(.otherMouseUp, button: 2)
        send(.otherMouseDown, button: 4)
        XCTAssertEqual(received, [.mouseDown(2), .mouseUp(2), .mouseDown(4)])
    }

    func testOtherEventsAreNotShortcuts() {
        send(.mouseDown)
        send(.mouseUp)
        send(.otherMouseDown)
        send(.keyDown)
        send(.modifiersChanged)
        send(.modifiersChanged, key: 57)
        send(.scroll)
        XCTAssertEqual(received, [])
    }

    func testModifiersCarryTheFlagsThatAreHeld() {
        send(.modifiersChanged, key: 59, .control)
        send(.modifiersChanged, key: 56, [.control, .shift])
        send(.modifiersChanged, key: 59, .shift)
        send(.modifiersChanged, key: 56)
        XCTAssertEqual(received, [
            .modifierChanged(keyCode: 59, flags: control, isPressed: true),
            .modifierChanged(keyCode: 56, flags: control | shift, isPressed: true),
            .modifierChanged(keyCode: 59, flags: shift, isPressed: false),
            .modifierChanged(keyCode: 56, flags: 0, isPressed: false),
        ])
    }

    func testLeftAndRightModifiersAreReleasedApart() {
        send(.modifiersChanged, key: 56, .shift)
        send(.modifiersChanged, key: 60, .shift)
        send(.modifiersChanged, key: 56, .shift)
        send(.modifiersChanged, key: 60)
        XCTAssertEqual(received, [
            .modifierChanged(keyCode: 56, flags: shift, isPressed: true),
            .modifierChanged(keyCode: 60, flags: shift, isPressed: true),
            .modifierChanged(keyCode: 56, flags: shift, isPressed: false),
            .modifierChanged(keyCode: 60, flags: 0, isPressed: false),
        ])
    }

    func testAMissedModifierReleaseIsSentWithTheNextEvent() {
        send(.modifiersChanged, key: 59, .control)
        send(.keyDown, key: 49)
        send(.modifiersChanged, key: 59, .control)
        XCTAssertEqual(received, [
            .modifierChanged(keyCode: 59, flags: control, isPressed: true),
            .modifierChanged(keyCode: 59, flags: 0, isPressed: false),
            .keyDown(49, isRepeat: false),
            .modifierChanged(keyCode: 59, flags: control, isPressed: true),
        ])
    }

    func testCancelledMonitorIsRemoved() {
        XCTAssertEqual(input.localMonitorCount, 1)
        observation?.cancel()
        XCTAssertEqual(input.localMonitorCount, 0)
        send(.keyDown, key: 49)
        XCTAssertEqual(received, [])
    }

    func testCopyKeepsTheButtonNumber() {
        let event = DesktopInputEvent(typeMask: 1, location: .zero, buttonNumber: 3)
        XCTAssertEqual(event.copy(clickCount: 2).buttonNumber, 3)
        XCTAssertEqual(event.copy(buttonNumber: 4).buttonNumber, 4)
        XCTAssertEqual(DesktopInputEvent(typeMask: 1, location: .zero, buttonNumber: -1).buttonNumber, 0)
    }
}

import AppKit
import Carbon
import LoomAppKit; import Colors
import XCTest
@testable import SettingsUI

final class SettingsSearchKeyboardTests: XCTestCase {
    func testRouteDependsOnlyOnFocusAndKey() {
        XCTAssertEqual(SettingsSearchKeyRoute.keys.map { SettingsSearchKeyRoute($0, isFocused: true) }, [.dismiss, .editor, .editor])
        XCTAssertEqual(SettingsSearchKeyRoute.keys.map { SettingsSearchKeyRoute($0, isFocused: false) }, [.rejected, .rejected, .rejected])
        XCTAssertEqual(SettingsSearchKeyRoute(.UpArrow, isFocused: true), .rejected)
    }

    func testReactivationSwitchingAndDeactivationLeaveNoStaleHandlers() throws {
        let window = settingsTestWindow()
        defer { window.close() }
        let keyboard = SettingsSearchKeyboard()
        let inputs = [0, 40].map { NSTextView(frame: NSRect(x: 0, y: $0, width: 240, height: 30)) }
        inputs.forEach { window.contentView?.addSubview($0) }
        let navigation = NSObject()
        var log: [String] = []
        for key in SettingsSearchKeyRoute.keys {
            window.set(handler: { _ in log.append("navigation \(key)"); return .invoked }, with: navigation, for: key, priority: .medium)
        }
        func press(_ input: NSTextView, expecting expected: [String], line: UInt = #line) throws {
            log = []
            XCTAssertTrue(window.makeFirstResponder(input), line: line)
            for key in SettingsSearchKeyRoute.keys { try send(Int(key.rawValue), characters: "", in: window) }
            XCTAssertEqual(log, expected, line: line)
        }
        let navigated = SettingsSearchKeyRoute.keys.map { "navigation \($0)" }

        keyboard.activate(in: window, input: inputs[0]) { log.append("first") }
        keyboard.activate(in: window, input: inputs[0]) { log.append("duplicate") }
        try press(inputs[0], expecting: ["first"])
        try press(inputs[1], expecting: navigated)

        keyboard.activate(in: window, input: inputs[1]) { log.append("second") }
        try press(inputs[1], expecting: ["second"])
        try press(inputs[0], expecting: navigated)

        window.set(escape: { [unowned window] _ in
            keyboard.deactivate()
            keyboard.activate(in: window, input: inputs[1]) { log.append("reactivated") }
            return .rejected
        }, with: self, priority: .supreme)
        try press(inputs[1], expecting: ["navigation Escape"])
        window.removeAllHandlers(for: self)
        XCTAssertTrue(window.firstResponder === inputs[1])
        try send(kVK_Escape, characters: "\u{1B}", in: window)
        XCTAssertEqual(log, ["navigation Escape", "reactivated"])

        window.set(escape: { _ in keyboard.deactivate(); return .rejected }, with: navigation, priority: .supreme)
        try press(inputs[1], expecting: navigated)
    }

    func testFocusedSearchRoutesArrowsToEditorAndEscapeToSearchBeforeNavigation() throws {
        let window = settingsTestWindow()
        let keyboard = SettingsSearchKeyboard()
        defer {
            keyboard.deactivate()
            window.close()
        }

        let input = NSTextView(frame: NSRect(x: 0, y: 0, width: 240, height: 30))
        window.contentView?.addSubview(input)
        input.string = "privacy"
        XCTAssertTrue(window.makeFirstResponder(input))
        input.setSelectedRange(NSRange(location: 3, length: 0))

        let navigation = NSObject()
        var navigationKeys: [UInt16] = []
        let handleNavigation: (PlatformInputEvent) -> KeyHandlerResult = { event in
            event.keyPress.map { navigationKeys.append($0) }
            return .invoked
        }
        window.set(handler: handleNavigation, with: navigation, for: .LeftArrow, priority: .medium)
        window.set(handler: handleNavigation, with: navigation, for: .RightArrow, priority: .medium)
        window.set(escape: handleNavigation, with: navigation, priority: .medium)

        var dismissedQueries: [String] = []
        keyboard.activate(in: window, input: input) { [weak keyboard, weak window] in
            dismissedQueries.append(input.string)
            input.string = ""
            _ = window?.makeFirstResponder(nil)
            keyboard?.deactivate()
        }
        try send(kVK_LeftArrow, characters: "\u{F702}", in: window)
        XCTAssertEqual(input.selectedRange(), NSRange(location: 2, length: 0))
        try send(kVK_RightArrow, characters: "\u{F703}", in: window)
        XCTAssertEqual(input.selectedRange(), NSRange(location: 3, length: 0))
        try send(kVK_LeftArrow, characters: "\u{F702}", modifiers: .shift, in: window)
        XCTAssertEqual(input.selectedRange(), NSRange(location: 2, length: 1))

        try send(kVK_Escape, characters: "\u{1B}", in: window)
        XCTAssertEqual(input.string, "")
        XCTAssertFalse(window.firstResponder === input)
        XCTAssertEqual(dismissedQueries, ["privacy"])
        XCTAssertTrue(navigationKeys.isEmpty)

        try send(kVK_Escape, characters: "\u{1B}", in: window)
        XCTAssertEqual(dismissedQueries, ["privacy"])
        XCTAssertEqual(navigationKeys, [UInt16(kVK_Escape)])
    }

    func testMenuPasteStaysInSearchUntilItsResponderRegistrationEnds() {
        let window = settingsTestWindow()
        defer { window.close() }
        let keyboard = SettingsSearchKeyboard()
        let search = PasteProbeEditor(frame: NSRect(x: 0, y: 0, width: 240, height: 30))
        let lower = PasteProbeEditor(frame: NSRect(x: 0, y: 40, width: 240, height: 30))
        window.contentView?.addSubview(search)
        window.contentView?.addSubview(lower)
        window.set(responder: { lower }, with: lower, priority: .low)
        XCTAssertTrue(window.makeFirstResponder(search))
        keyboard.activate(in: window, input: search, dismiss: {})

        window.pasteToFirstResponder(window)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        XCTAssertEqual(search.pasteCount, 1)
        XCTAssertEqual(lower.pasteCount, 0)

        keyboard.deactivate()
        XCTAssertTrue(window.makeFirstResponder(nil))
        window.pasteToFirstResponder(window)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        XCTAssertEqual(search.pasteCount, 1)
        XCTAssertEqual(lower.pasteCount, 1)
    }

    private func send(_ keyCode: Int, characters: String, modifiers: NSEvent.ModifierFlags = [], in window: Window) throws {
        let event = try XCTUnwrap(SettingsTestEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 1, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(keyCode)) as? SettingsTestEvent)
        event.target = window
        XCTAssertTrue(event.window === window)
        window.sendEvent(event)
    }
}

private final class PasteProbeEditor: NSTextView {
    private(set) var pasteCount = 0

    override func paste(_ sender: Any?) {
        pasteCount += 1
    }
}

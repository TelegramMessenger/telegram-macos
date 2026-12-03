import AppKit
import Carbon
import TGUIKit
import XCTest
@testable import SettingsUI

final class SettingsSearchKeyboardTests: XCTestCase {
    func testFocusedSearchRoutesArrowsToEditorAndEscapeToSearchBeforeNavigation() throws {
        let window = makeWindow()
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
        let handleNavigation: (NSEvent) -> KeyHandlerResult = { event in
            navigationKeys.append(event.keyCode)
            return .invoked
        }
        window.set(handler: handleNavigation, with: navigation, for: .LeftArrow, priority: .medium)
        window.set(handler: handleNavigation, with: navigation, for: .RightArrow, priority: .medium)
        window.set(escape: handleNavigation, with: navigation, priority: .medium)

        var dismissedQueries: [String] = []
        func activateSearch(_ input: NSTextView) {
            keyboard.activate(in: window, input: input) { [weak keyboard, weak window] in
                dismissedQueries.append(input.string)
                input.string = ""
                _ = window?.makeFirstResponder(nil)
                keyboard?.deactivate()
            }
        }
        activateSearch(input)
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

        XCTAssertTrue(window.makeFirstResponder(input))
        activateSearch(input)
        let replacement = NSTextView(frame: input.frame)
        window.contentView?.addSubview(replacement)
        XCTAssertTrue(window.makeFirstResponder(replacement))
        try send(kVK_LeftArrow, characters: "\u{F702}", in: window)
        XCTAssertEqual(navigationKeys, [UInt16(kVK_LeftArrow)])

        activateSearch(replacement)
        try send(kVK_Escape, characters: "\u{1B}", in: window)
        XCTAssertEqual(dismissedQueries, ["privacy", ""])
        try send(kVK_Escape, characters: "\u{1B}", in: window)
        XCTAssertEqual(navigationKeys, [UInt16(kVK_LeftArrow), UInt16(kVK_Escape)])
    }

    func testMenuPasteStaysInSearchUntilItsResponderRegistrationEnds() {
        let window = makeWindow()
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

    private func makeWindow() -> Window {
        _ = NSApplication.shared
        let window = EditingWindow(contentRect: NSRect(x: -19000, y: 0, width: 240, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.orderBack(nil)
        return window
    }

    private func send(_ keyCode: Int, characters: String, modifiers: NSEvent.ModifierFlags = [], in window: Window) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 1, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(keyCode)))
        XCTAssertTrue(event.window === window)
        window.sendEvent(event)
    }
}

private final class EditingWindow: Window {
    override var isKeyWindow: Bool { true }
}

private final class PasteProbeEditor: NSTextView {
    private(set) var pasteCount = 0

    override func paste(_ sender: Any?) {
        pasteCount += 1
    }
}

import InputDataUI
import LoomApp
import PlatformServices
import Strings
import XCTest
@testable import SettingsUI

final class SettingsSearchKeyboardTests: XCTestCase {
    func testReactivationSwitchingAndDeactivationLeaveNoStaleHandlers() {
        let window = settingsTestWindow(), handlers: HandlerWindow = window
        defer { window.close() }
        let keyboard = SettingsSearchKeyboard()
        #if os(macOS)
        let inputs: [LoomFocusTarget] = [0, 40].map { NSTextView(frame: NSRect(x: 0, y: $0, width: 240, height: 30)) }
        inputs.forEach { window.contentView?.addSubview($0 as! NSTextView) }
        #else
        let inputs = [FocusProbe(), FocusProbe()]
        #endif
        let navigation = NSObject()
        var log: [String] = []
        for key in SettingsSearchKeyRoute.keys {
            handlers.set(key, nil, with: navigation, priority: .medium) { _ in log.append("navigation \(key)"); return .invoked }
        }
        func press(_ input: LoomFocusTarget, expecting expected: [String], line: UInt = #line) {
            log = []
            XCTAssertTrue(window.makeFirstResponder(input), line: line)
            for key in SettingsSearchKeyRoute.keys { UITestBootstrap.press(key, in: window) }
            XCTAssertEqual(log, expected, line: line)
        }
        let navigated = SettingsSearchKeyRoute.keys.map { "navigation \($0)" }

        keyboard.activate(in: window, input: inputs[0]) { log.append("first") }
        keyboard.activate(in: window, input: inputs[0]) { log.append("duplicate") }
        press(inputs[0], expecting: ["first"])
        press(inputs[1], expecting: navigated)

        keyboard.activate(in: window, input: inputs[1]) { log.append("second") }
        press(inputs[1], expecting: ["second"])
        press(inputs[0], expecting: navigated)

        handlers.set(.Escape, nil, with: self, priority: .supreme) { [unowned window] _ in
            keyboard.deactivate()
            keyboard.activate(in: window, input: inputs[1]) { log.append("reactivated") }
            return .rejected
        }
        press(inputs[1], expecting: ["navigation Escape"])
        handlers.removeAllHandlers(for: self)
        XCTAssertTrue(window.focusTarget === inputs[1])
        UITestBootstrap.press(.Escape, "\u{1B}", in: window)
        XCTAssertEqual(log, ["navigation Escape", "reactivated"])

        handlers.set(.Escape, nil, with: navigation, priority: .supreme) { _ in keyboard.deactivate(); return .rejected }
        press(inputs[1], expecting: navigated)
    }

    func testAFieldThatTakesTheKeyboardAfterActivationKeepsEscapeFromNavigation() {
        let window = settingsTestWindow(), handlers: HandlerWindow = window, keyboard = SettingsSearchKeyboard()
        defer { window.close() }
        #if os(macOS)
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 240, height: 30))
        window.contentView?.addSubview(field)
        #else
        let field = FocusProbe()
        #endif
        var input: LoomFocusTarget?, log: [String] = []
        handlers.set(.Escape, nil, with: self, priority: .low) { _ in log.append("navigation"); return .invoked }
        keyboard.activate(in: window, input: input) { log.append("search") }
        UITestBootstrap.press(.Escape, "\u{1B}", in: window)
        input = field
        XCTAssertTrue(window.makeFirstResponder(field))
        UITestBootstrap.press(.Escape, "\u{1B}", in: window)
        XCTAssertEqual(log, ["navigation", "search"])
        handlers.removeAllHandlers(for: self)
        keyboard.deactivate()
    }

    #if os(macOS)
    func testFocusedSearchRoutesArrowsToEditorAndEscapeToSearchBeforeNavigation() {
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
        UITestBootstrap.press(.LeftArrow, "\u{F702}", in: window)
        XCTAssertEqual(input.selectedRange(), NSRange(location: 2, length: 0))
        UITestBootstrap.press(.RightArrow, "\u{F703}", in: window)
        XCTAssertEqual(input.selectedRange(), NSRange(location: 3, length: 0))
        UITestBootstrap.press(.LeftArrow, "\u{F702}", .shift, in: window)
        XCTAssertEqual(input.selectedRange(), NSRange(location: 2, length: 1))

        UITestBootstrap.press(.Escape, "\u{1B}", in: window)
        XCTAssertEqual(input.string, "")
        XCTAssertFalse(window.firstResponder === input)
        XCTAssertEqual(dismissedQueries, ["privacy"])
        XCTAssertTrue(navigationKeys.isEmpty)

        UITestBootstrap.press(.Escape, "\u{1B}", in: window)
        XCTAssertEqual(dismissedQueries, ["privacy"])
        XCTAssertEqual(navigationKeys, [KeyboardKey.Escape.rawValue])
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
    #endif
}

#if os(macOS)
private final class PasteProbeEditor: NSTextView {
    private(set) var pasteCount = 0

    override func paste(_ sender: Any?) {
        pasteCount += 1
    }
}
#else
private final class FocusProbe: LoomFocusTarget {}
#endif

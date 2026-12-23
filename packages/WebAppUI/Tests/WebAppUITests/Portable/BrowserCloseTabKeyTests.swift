import PlatformServices
import XCTest
@testable import WebAppUI

final class BrowserCloseTabKeyTests: XCTestCase {
    private func shortcut(_ characters: String?, keyCode: UInt16?, modifiers: DesktopKeyModifiers = .meta) -> BrowserShortcut? {
        let event = DesktopInputEvent(typeMask: DesktopInputEvent.mask(for: .keyDown), kind: .keyDown,
                                      characters: characters, keyPress: keyCode, modifiers: modifiers, location: .zero)
        return BrowserShortcut(event)
    }

    func testCloseTabFollowsTheLayoutCharacterNotTheKeyPosition() {
        XCTAssertNil(shortcut("z", keyCode: 13))
        XCTAssertEqual(shortcut("w", keyCode: 6), .closeTab)
        XCTAssertEqual(shortcut("W", keyCode: nil, modifiers: [.meta, .shift]), .closeTab)
        XCTAssertEqual(shortcut("w", keyCode: 18), .closeTab)
    }

    func testCloseTabNeedsACharacter() {
        XCTAssertNil(shortcut(nil, keyCode: 13))
        XCTAssertNil(shortcut("", keyCode: 13))
    }

    func testShortcutsRequireCommand() {
        XCTAssertNil(shortcut("w", keyCode: 13, modifiers: []))
        XCTAssertNil(shortcut("w", keyCode: 13, modifiers: .control))
        XCTAssertNil(shortcut("1", keyCode: 18, modifiers: []))
        XCTAssertNil(shortcut(nil, keyCode: 53, modifiers: []))
    }

    func testEscapeAndNumberRowKeysGoToTheWindow() {
        for code: UInt16 in [53, 29, 18, 19, 20, 21, 23, 22, 26, 28, 25] {
            XCTAssertEqual(shortcut(nil, keyCode: code), .forwardToWindow, "key code \(code)")
        }
        XCTAssertNil(shortcut("1", keyCode: 83))
        XCTAssertNil(shortcut("=", keyCode: 24))
    }
}

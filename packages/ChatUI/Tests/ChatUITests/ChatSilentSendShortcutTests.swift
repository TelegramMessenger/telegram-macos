import AppKit
import LoomAppKit; import Colors
import XCTest
@testable import ChatUI

final class ChatSilentSendShortcutTests: XCTestCase {
    private func event(_ code: UInt16 = 36, flags: NSEvent.ModifierFlags = [.command, .shift], repeated: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: repeated, keyCode: code)!
    }

    func testExactModifiersAndBothReturnKeys() {
        XCTAssertTrue(ChatSilentSendShortcut.matches(event()))
        XCTAssertTrue(ChatSilentSendShortcut.matches(event(76)))
        XCTAssertTrue(ChatSilentSendShortcut.matches(event(flags: [.command, .shift, .capsLock, .numericPad, .function])))
        let flags: [NSEvent.ModifierFlags] = [[], .command, .shift, [.command, .shift, .option], [.command, .shift, .control]]
        for value in flags {
            XCTAssertFalse(ChatSilentSendShortcut.matches(event(flags: value)))
        }
        XCTAssertFalse(ChatSilentSendShortcut.matches(event(1)))
    }

    func testOnlyAvailableMatchingMenuItemInvokes() {
        var calls: [String] = []
        let hidden = ContextMenuItem("Hidden", handler: { calls.append("hidden") })
        hidden.keyEquivalent = "\r"
        hidden.keyEquivalentModifierMask = [.command, .shift]
        hidden.isHidden = true
        let disabled = ContextMenuItem("Disabled", handler: { calls.append("disabled") })
        disabled.keyEquivalent = "\r"
        disabled.keyEquivalentModifierMask = [.command, .shift]
        disabled.isEnabled = false
        let ordinary = ContextMenuItem("Ordinary", handler: { calls.append("ordinary") })
        let silent = ContextMenuItem("Silent", handler: { calls.append("silent") })
        silent.keyEquivalent = "\r"
        silent.keyEquivalentModifierMask = [.command, .shift]
        ChatSilentSendShortcut.invoke(in: [hidden, disabled, ordinary, silent])
        XCTAssertEqual(calls, ["silent"])
        ChatSilentSendShortcut.invoke(in: [hidden, disabled, ordinary])
        ChatSilentSendShortcut.invoke(in: nil)
        XCTAssertEqual(calls, ["silent"])
    }
}

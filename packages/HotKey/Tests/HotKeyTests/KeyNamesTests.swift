import HotKey
import XCTest

final class KeyNamesTests: XCTestCase {
    private let control: UInt = 1 << 18, option: UInt = 1 << 19, shift: UInt = 1 << 17, command: UInt = 1 << 20
    private let named: [(key: String, code: UInt16, name: String)] = [
        ("return", 36, "↩"), ("tab", 48, "⇥"), ("space", 49, "⎵"), ("delete", 51, "⌫"), ("escape", 53, "⎋"), ("forward delete", 117, "⌦"),
        ("caps lock", 57, "⇪"), ("right shift", 60, "⇧"), ("right option", 61, "⌥"), ("right control", 62, "⌃"), ("function", 63, "fn"),
        ("volume up", 72, "🔊"), ("volume down", 73, "🔈"), ("mute", 74, "🔇"),
        ("F1", 122, "F1"), ("F2", 120, "F2"), ("F3", 99, "F3"), ("F4", 118, "F4"), ("F5", 96, "F5"),
        ("F6", 97, "F6"), ("F7", 98, "F7"), ("F8", 100, "F8"), ("F9", 101, "F9"), ("F10", 109, "F10"),
        ("F11", 103, "F11"), ("F12", 111, "F12"), ("F13", 105, "F13"), ("F14", 107, "F14"), ("F15", 113, "F15"),
        ("F16", 106, "F16"), ("F17", 64, "F17"), ("F18", 79, "F18"), ("F19", 80, "F19"), ("F20", 90, "F20"),
        ("home", 115, "↖"), ("end", 119, "↘"), ("page up", 116, "⇞"), ("page down", 121, "⇟"),
        ("left arrow", 123, "←"), ("right arrow", 124, "→"), ("down arrow", 125, "↓"), ("up arrow", 126, "↑"),
    ]
    private let leftModifiers: [(key: String, code: UInt16)] = [("command", 55), ("shift", 56), ("option", 58), ("control", 59)]

    func testNamedKeysNeverAskTheLayout() {
        for (key, code, name) in named {
            XCTAssertEqual(KeyNames.text(keyCode: code) { _ in "layout" }, name, key)
            XCTAssertEqual(KeyNames.text(keyCode: code, modifiers: option) { _ in "layout" }, "⌥" + name, key)
        }
    }

    func testEveryOtherKeyIsNamedByTheLayout() {
        let known = Set(named.map { $0.code } + leftModifiers.map { $0.code })
        XCTAssertEqual(known.count, named.count + leftModifiers.count)
        for code in UInt16.min ... UInt16.max where !known.contains(code) {
            XCTAssertEqual(KeyNames.text(keyCode: code) { "key \($0)" }, "key \(code)")
        }
    }

    func testHeldModifiersComeFirstInAFixedOrder() {
        let glyphs = [(control, "⌃"), (option, "⌥"), (shift, "⇧"), (command, "⌘")]
        for combination in 0 ..< 1 << glyphs.count {
            let held = glyphs.indices.filter { combination & 1 << $0 != 0 }.map { glyphs[$0] }
            let modifiers = held.reduce(0) { $0 | $1.0 }, prefix = held.map { $0.1 }.joined()
            XCTAssertEqual(KeyNames.text(keyCode: 0, modifiers: modifiers) { _ in "a" }, prefix + "a")
            XCTAssertEqual(KeyNames.text(keyCode: 0, modifiers: ~(control | option | shift | command) | modifiers) { _ in "a" }, prefix + "a")
        }
    }

    func testALeftModifierIsNamedOnlyByItsFlag() {
        for (key, code) in leftModifiers {
            XCTAssertEqual(KeyNames.text(keyCode: code) { _ in "layout" }, "", key)
            XCTAssertEqual(KeyNames.text(keyCode: code, modifiers: control | shift) { _ in "layout" }, "⌃⇧", key)
        }
    }

    func testARightModifierRepeatsTheGlyphOfItsFlag() {
        XCTAssertEqual(KeyNames.text(keyCode: 60, modifiers: shift) { _ in nil }, "⇧⇧")
        XCTAssertEqual(KeyNames.text(keyCode: 61, modifiers: option) { _ in nil }, "⌥⌥")
        XCTAssertEqual(KeyNames.text(keyCode: 62, modifiers: control) { _ in nil }, "⌃⌃")
    }

    func testAKeyWithoutACharacterAddsNothing() {
        XCTAssertEqual(KeyNames.text(keyCode: 54) { _ in nil }, "")
        XCTAssertEqual(KeyNames.text(keyCode: 54, modifiers: command) { _ in nil }, "⌘")
    }
}

import InAppSettings
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import Strings
import SwiftSignalKit
import ThemeSettings
import XCTest
@testable import GroupCallScreenUI

final class PushToTalkKeyLabelTests: XCTestCase {
    private let shift: UInt = 1 << 17, control: UInt = 1 << 18, option: UInt = 1 << 19, command: UInt = 1 << 20

    #if os(macOS)
    private let system = "⌘"
    #elseif os(Windows)
    private let system = "Win"
    #else
    private let system = "Super"
    #endif

    func testTheSettingsNameTheKeysOfTheKeyboardInFrontOfThePerson() throws {
        #if os(macOS)
        let expected = ["⎵", "⌥⎵", "⌃⌥⇧↩", "⌘⎵", "⌃⌘⎵", "⌘", "⌃ + MOUSE3", "⌘ + MOUSE3", "F5"]
        #else
        let expected = ["Space", "Alt+Space", "Ctrl+Alt+Shift+Enter", "\(system)+Space", "\(system)+Ctrl+Space", system, "Ctrl + MOUSE3", "\(system) + MOUSE3", "F5"]
        #endif
        let shown = try [
            text(keys: [49]), text(keys: [49], held: [(58, option)]), text(keys: [36], held: [(59, control), (58, control | option), (56, control | option | shift)]),
            text(keys: [49], held: [(55, command)]), text(keys: [49], held: [(59, control), (55, control | command)]), text(held: [(55, command)]),
            text(held: [(59, control)], mouse: [3]), text(held: [(55, command)], mouse: [3]), text(keys: [96]),
        ]
        XCTAssertEqual(shown.map(\.label), expected)
        XCTAssertEqual(shown.map(\.spoken), expected)
    }

    func testTheWindowLeavesOnlyTheChosenKeyToTheCall() {
        #if os(macOS)
        let held: PlatformModifierFlags = .control, win: KeyboardShortcut? = KeyboardShortcut(.Q, .command)
        #else
        let held: PlatformModifierFlags = .command, win: KeyboardShortcut? = nil
        final class French: HeadlessInputHost, DesktopKeyLayoutHost {
            let keyLayouts = [DesktopKeyLayout { $0 == 0x1e ? "q" : "a" }]
        }
        XCTAssertEqual(shortcut([0], [(59, control)], character: DesktopInput(host: French()).latinCharacter), KeyboardShortcut(.Q, held))
        #endif
        func shortcut(_ keys: [UInt16], _ held: [(UInt16, UInt)] = [], mouse: [Int] = [], character: (UInt16) -> String? = { _ in nil }) -> KeyboardShortcut? {
            PushToTalkValue(keyCodes: keys, otherMouse: mouse, modifierFlags: held.map { .init(keyCode: $0.0, flag: $0.1) }, string: "").windowShortcut(character: character)
        }
        XCTAssertEqual(shortcut([12], [(59, control)]), KeyboardShortcut(.Q, held))
        XCTAssertEqual(shortcut([12], [(59, control), (56, control | shift)]), KeyboardShortcut(.Q, [held, .shift]))
        XCTAssertEqual(shortcut([103]), KeyboardShortcut(.F11))
        XCTAssertEqual(shortcut([12], [(55, command)]), win)
        for none in [shortcut([12], [(59, control), (62, control)]), shortcut([12, 13]), shortcut([12], mouse: [3]), shortcut([], [(59, control)])] { XCTAssertNil(none) }
    }

    func testTheKeyIsFreeAgainWhenTheCallStopsListening() {
        let chosen = VoiceCallSettings.defaultSettings.with(\.pushToTalk, PushToTalkValue(keyCodes: [103], otherMouse: [], modifierFlags: [], string: "F11"))
        let settings = ValuePromise(chosen.with(\.mode, .pushToTalk))
        let monitors = [0, 1].map { _ in KeyboardGlobalHandler(mode: .local(nil, isTyping: { false })) }
        var call: PushToTalk? = PushToTalk(settings: settings.get(), monitor: monitors[0], spaceMonitor: monitors[1])
        XCTAssertEqual(Shortcuts.shared.callKey(), KeyboardShortcut(.F11))
        for (mode, key) in [(VoiceChatInputMode.none, nil), (.always, KeyboardShortcut(.F11))] {
            settings.set(chosen.with(\.mode, mode))
            XCTAssertEqual(Shortcuts.shared.callKey(), key)
        }
        withExtendedLifetime(call) {}
        call = nil
        XCTAssertNil(Shortcuts.shared.callKey())
    }

    private func text(keys: [UInt16] = [], held: [(code: UInt16, flags: UInt)] = [], mouse: [Int] = []) throws -> (label: String, spoken: String) {
        let value = PushToTalkValue(keyCodes: keys, otherMouse: mouse, modifierFlags: held.map { .init(keyCode: $0.code, flag: $0.flags) }, string: "")
        var names: Value = .null
        let named = expectation(description: "named")
        named.expectedFulfillmentCount = 2
        let disposable = GroupCallSettingsInput.named(.single(VoiceCallSettings.defaultSettings.with(\.pushToTalk, value))).start(next: {
            names = $0.shortcut
            named.fulfill()
        })
        defer { disposable.dispose() }
        NotificationCenter.default.post(name: Platform.current.input.keyboardSelectionDidChange, object: nil)
        wait(for: [named], timeout: 10)

        let document = try LoomScreenSource.bundled(id: "calls.groupsettings", bundle: .module).bundledDocument()
        let call: Value = .record(["ready": .bool(true), "canManage": .bool(true), "title": "", "isStream": .bool(false), "mode": "pushToTalk", "shortcut": names, "permission": .bool(true),
                                   "noise": .bool(false), "timeOffset": .int(0), "peers": .list([])])
        let runtime = LoomRustSession(document: document, environment: DefaultEnvironment(strings: [:]), initialState: ["call": call], trust: .app)
        _ = runtime.flush()
        var row: Element?
        runtime.root.forEachDescendant { if $0.style.id == "shortcut" { row = $0 } }
        let shown = try XCTUnwrap(row)
        var texts: [String] = []
        shown.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
        return try (XCTUnwrap(texts.first), shown.style.accessibilityValue.text)
    }
}

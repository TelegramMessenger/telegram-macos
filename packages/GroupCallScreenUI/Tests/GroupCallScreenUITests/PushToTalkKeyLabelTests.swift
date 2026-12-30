import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegram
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

    func testEveryOtherKeyIsNamedByTheLayout() throws {
        let known: Set<Int> = [
            36, 48, 49, 51, 53, 117, 57, 60, 61, 62, 63, 72, 73, 74,
            122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
            115, 119, 116, 121, 123, 124, 125, 126, 55, 56, 58, 59,
        ]
        XCTAssertEqual(known.count, 46)
        for start in stride(from: 0, through: Int(UInt16.max), by: 256) {
            let codes = (start ..< start + 256).filter { !known.contains($0) }.map { UInt16($0) }
            let value = PushToTalkValue(keyCodes: codes, otherMouse: [], modifierFlags: [], string: "")
            let names = PushToTalkShortcut(value) { "key\($0)" }
            let expected = codes.map { "KEY\($0)" }.joined(separator: " + ")
            XCTAssertEqual(try text(names: names.loomValue).label, expected)
        }
    }

    func testOnlyShortcutFlagsReachTheLabel() throws {
        let flags = [control, option, shift, command]
        let unrelated = ~flags.reduce(0, |)
        for mask in 0 ..< 16 {
            let selected = flags.indices.map { mask & (1 << $0) != 0 }
            let held = flags.indices.filter { selected[$0] }.reduce(UInt(0)) { $0 | flags[$1] }
            for bits in [held, held | unrelated] {
                let value = PushToTalkValue(keyCodes: [], otherMouse: [], modifierFlags: [.init(keyCode: 55, flag: bits)], string: "")
                let key = try XCTUnwrap(PushToTalkShortcut(value) { _ in nil }.modifier)
                XCTAssertEqual([key.control, key.option, key.shift, key.command], selected)
            }
        }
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

        return try text(names: names)
    }

    private func text(names: Value) throws -> (label: String, spoken: String) {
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

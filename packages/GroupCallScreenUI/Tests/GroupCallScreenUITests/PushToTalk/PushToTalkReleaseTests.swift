import XCTest
import AppKit
import LoomAppKit; import Colors
import LoomUI
import PlatformServices
import InAppSettings
import SwiftSignalKit
import TelegramCallsCore
@testable import GroupCallScreenUI

private extension PlatformShortcutEvent {
    static func modifierChanged(_ value: PushToTalkValue.ModifierFlag, isPressed: Bool) -> Self {
        .modifierChanged(keyCode: value.keyCode, flags: value.flag, isPressed: isPressed)
    }
}

final class PushToTalkReleaseTests: XCTestCase {
    private var window: Window!
    private var handler: KeyboardGlobalHandler!

    override func setUp() {
        super.setUp()
        window = Window(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        handler = localHandler()
        addTeardownBlock { [weak self] in self?.handler = nil }
    }

    private func localHandler() -> KeyboardGlobalHandler {
        KeyboardGlobalHandler(mode: .local(window, isTyping: { [weak window] in window?.hasEditableTextResponder == true }))
    }

    private func press(_ input: PlatformShortcutEvent, elsewhere: Bool = false, on target: KeyboardGlobalHandler? = nil) {
        (target ?? handler).process(input, windowNumber: window.windowNumber + (elsewhere ? 1000 : 0))
    }

    func testInterruptedShortcutRecordingDiscardsThePartialBinding() {
        var results: [PushToTalkValue?] = []
        for key: UInt16 in [0, 1] {
            handler.recordShortcut { results.append($0) }
            press(.keyDown(key, isRepeat: false))
            if key == 0 { NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window) }
            press(.keyUp(key))
        }
        XCTAssertEqual(results, [nil, PushToTalkValue(keyCodes: [1], otherMouse: [], modifierFlags: [], string: "")])
    }

    func testNativeModifierEvents() {
        for (code, flag) in [(54, .command), (55, .command), (56, .shift), (57, .capsLock), (58, .option), (59, .control), (60, .shift), (61, .option), (62, .control), (63, .function)] as [(UInt16, NSEvent.ModifierFlags)] {
            let binding = PushToTalkValue(keyCodes: [], otherMouse: [], modifierFlags: [.init(keyCode: code, flag: flag.rawValue)], string: "")
            var changes: [PushToTalkHold.Change] = []
            handler.setHandler(binding) { changes.append($0) }
            for flags in [[], flag, []] {
                NSApplication.shared.sendEvent(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!)
            }
            XCTAssertEqual(changes, [.began, .ended(.init(keyCodes: binding.keyCodes, otherMouse: binding.otherMouse, modifierFlags: binding.modifierFlags.map { .init(keyCode: $0.keyCode, flag: $0.flag) }, string: binding.string), isCancelled: false)], "\(code)")
        }
    }

    func testTypingDoesNotStartAHold() {
        let space = PushToTalkValue(keyCodes: [49], otherMouse: [], modifierFlags: [], string: "")
        var changes: [PushToTalkHold.Change] = []
        handler.setHandler(space) { changes.append($0) }
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        window.contentView?.addSubview(field)

        XCTAssertTrue(window.makeFirstResponder(field))
        press(.keyDown(49, isRepeat: false))
        press(.keyUp(49))
        XCTAssertEqual(changes, [])

        XCTAssertTrue(window.makeFirstResponder(nil))
        press(.keyDown(49, isRepeat: false))
        XCTAssertTrue(window.makeFirstResponder(field))
        press(.keyUp(49))
        XCTAssertEqual(changes, [.began, .ended(.init(keyCodes: space.keyCodes, otherMouse: space.otherMouse, modifierFlags: [], string: space.string), isCancelled: false)])
    }

    func testShiftSpaceTogglesOnlyOnceInTheCallWindow() {
        let shift = PushToTalkValue.ModifierFlag(keyCode: 56, flag: NSEvent.ModifierFlags.shift.rawValue)
        let binding = PushToTalkValue(keyCodes: [49], otherMouse: [], modifierFlags: [shift], string: "⇧⎵")
        let settings = VoiceCallSettings.defaultSettings.withUpdatedMode(.always).withUpdatedPushToTalk(binding)
        let spaceHandler = localHandler()
        let pushToTalk = PushToTalk(settings: .single(settings), monitor: handler, spaceMonitor: spaceHandler)
        var updates: [PushToTalkEvent] = []
        pushToTalk.update = { updates.append($0) }

        press(.modifierChanged(shift, isPressed: true))
        press(.keyDown(49, isRepeat: false))
        press(.keyDown(49, isRepeat: false), on: spaceHandler)
        press(.modifierChanged(keyCode: 56, flags: 0, isPressed: false))
        press(.keyUp(49))
        press(.keyUp(49), on: spaceHandler)
        XCTAssertEqual(updates, [.toggle])
        _ = pushToTalk
    }

    func testOverlappingBindingAndSpaceHoldsStaySpeakingUntilBothRelease() {
        let spaceHandler = localHandler()
        var updates: [PushToTalkEvent] = []
        let pushToTalk = PushToTalk(settings: .single(Self.settings(.pushToTalk, 0)), monitor: handler, spaceMonitor: spaceHandler)
        pushToTalk.update = { updates.append($0) }

        press(.keyDown(0, isRepeat: false))
        press(.keyDown(49, isRepeat: false), on: spaceHandler)
        XCTAssertEqual(updates, [.speaking])

        press(.keyUp(0))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
        XCTAssertEqual(updates, [.speaking])

        press(.keyUp(49), on: spaceHandler)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
        XCTAssertEqual(updates, [.speaking, .waiting])
        _ = pushToTalk
    }

    private static func settings(_ mode: VoiceChatInputMode, _ key: UInt16) -> VoiceCallSettings {
        VoiceCallSettings.defaultSettings.withUpdatedMode(mode).withUpdatedPushToTalk(.init(keyCodes: [key], otherMouse: [], modifierFlags: [], string: ""))
    }

    func testHoldEndsOnceInBothModes() {
        func post(_ name: Notification.Name, _ object: Any? = nil, to center: NotificationCenter = NSWorkspace.shared.notificationCenter) -> (VoiceChatInputMode) -> Void {
            { _ in center.post(name: name, object: object) }
        }
        let source = ValuePromise<VoiceCallSettings>()
        var pushToTalk: PushToTalk?
        let cases: [(String, endsHold: Bool, (VoiceChatInputMode) -> Void)] = [
            ("unrelated setting", false, { source.set(Self.settings($0, 0).withUpdatedNoiseSuppression(false)) }),
            ("binding", true, { source.set(Self.settings($0, 1)) }),
            ("mode", true, { source.set(Self.settings($0 == .always ? .pushToTalk : .always, 0)) }),
            ("disabled", true, { _ in source.set(Self.settings(.none, 0)) }),
            ("removed", true, { _ in pushToTalk = nil }),
            ("window focus", true, post(NSWindow.didResignKeyNotification, window, to: .default)),
            ("application focus", true, post(NSApplication.didResignActiveNotification, to: .default)),
            ("sleep", true, post(NSWorkspace.willSleepNotification)),
            ("screen sleep", true, post(NSWorkspace.screensDidSleepNotification)),
            ("session switch", true, post(NSWorkspace.sessionDidResignActiveNotification)),
        ]
        for (name, endsHold, change) in cases {
            for mode in [VoiceChatInputMode.pushToTalk, .always] {
                let isToggle = mode == .always
                var updates: [PushToTalkEvent] = []
                source.set(Self.settings(mode, 0))
                pushToTalk = PushToTalk(settings: source.get(), monitor: handler, spaceMonitor: KeyboardGlobalHandler(mode: .local(nil, isTyping: { false })))
                pushToTalk?.update = { updates.append($0) }
                press(.keyDown(0, isRepeat: false), elsewhere: true)
                press(.keyUp(0), elsewhere: true)
                press(.keyDown(0, isRepeat: false))
                change(mode)
                XCTAssertEqual(updates, isToggle ? [] : endsHold ? [.speaking, .waiting] : [.speaking], "\(name) \(mode)")
                press(.keyDown(0, isRepeat: true))
                press(.keyUp(0), elsewhere: isToggle)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
                XCTAssertEqual(updates, !isToggle ? [.speaking, .waiting] : endsHold ? [] : [.toggle], "\(name) \(mode)")
            }
        }
    }
}

import LoomSignalBridge
import PlatformServices
import Strings
@testable import TelegramStart
import InAppSettings
import XCTest

final class StartMenuKeysTests: XCTestCase {
    private func press(_ key: KeyboardKey, _ modifiers: DesktopKeyModifiers = [], isARepeat: Bool = false, in window: PortableWindow) {
        window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, isARepeat: isARepeat, keyPress: key.rawValue, modifiers: modifiers, location: .zero))
    }

    func testTheKeysOfTheMacMenuBarWorkWithControl() {
        let window = PortableWindow(size: CGSize(width: 400, height: 300))
        var done: [String] = []
        StartMenuKeys.install([.Q: { done.append("quit") }, .M: { done.append("minimize") }, .W: { done.append("close") }], in: window)
        window.makeKeyAndOrderFront(nil)
        for (key, modifiers) in [(KeyboardKey.Q, DesktopKeyModifiers.meta), (.M, .meta), (.W, .meta), (.Q, []), (.W, []), (.Q, [.meta, .shift])] {
            press(key, modifiers, in: window)
        }
        XCTAssertEqual(done, ["quit", "minimize", "close"])
        let chosen = FastSettings.interfaceScale
        defer { FastSettings.interfaceScale = chosen }
        FastSettings.interfaceScale = 100
        StartMenuKeys.install(in: window)
        for (key, modifiers, scale) in [(KeyboardKey.Equal, DesktopKeyModifiers.meta, 110), (.Equal, [.meta, .shift], 125), (.Minus, .meta, 110), (.Zero, .meta, 100), (.Minus, [], 100)] {
            press(key, modifiers, in: window)
            XCTAssertEqual(FastSettings.interfaceScale, scale)
        }
    }

    func testTheTalkKeyOfARunningCallDoesNothingElse() {
        let window = PortableWindow(size: CGSize(width: 400, height: 300))
        var done: [String] = [], talkKey: KeyboardShortcut? = KeyboardShortcut(.Q, .command)
        Shortcuts.shared.callKey = { talkKey }
        defer { Shortcuts.shared.callKey = { nil } }
        StartMenuKeys.install([.Q: { done.append("quit") }, .M: { done.append("minimize") }], in: window)
        window.onToggleFullScreen = { _ in done.append("full screen") }
        window.makeKeyAndOrderFront(nil)
        press(.Q, .meta, in: window)
        press(.M, .meta, in: window)
        talkKey = KeyboardShortcut(.F11)
        press(.F11, in: window)
        XCTAssertEqual(done, ["minimize"])
        talkKey = nil
        press(.Q, .meta, in: window)
        press(.F11, in: window)
        XCTAssertEqual(done, ["minimize", "quit", "full screen"])
    }

    func testF11TurnsFullScreenOncePerPressAndControlWClosesTheWindow() {
        let window = PortableWindow(size: CGSize(width: 400, height: 300))
        var turns: [Bool] = []
        window.onToggleFullScreen = { turns.append($0) }
        StartMenuKeys.install([:], in: window)
        window.makeKeyAndOrderFront(nil)
        for isARepeat in [false, true, true, false] { press(.F11, isARepeat: isARepeat, in: window) }
        press(.W, .meta, in: window)
        XCTAssertEqual(turns + [window.isVisible], [true, false, false])
    }
}

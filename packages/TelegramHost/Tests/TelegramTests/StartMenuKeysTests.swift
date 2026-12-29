import LoomSignalBridge
import PlatformServices
import Strings
@testable import TelegramStart
import InAppSettings
import XCTest

func sendKeyPress(_ key: KeyboardKey, _ modifiers: DesktopKeyModifiers = [], isARepeat: Bool = false, in window: PortableWindow) {
    window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, clickCount: 1, isARepeat: isARepeat, keyPress: key.rawValue, modifiers: modifiers, location: .zero))
}

final class StartMenuKeysTests: XCTestCase {
    private lazy var window = PortableWindow(size: CGSize(width: 400, height: 300))
    override func setUp() {
        super.setUp()
        window.makeKeyAndOrderFront(nil)
    }

    func testTheKeysOfTheMacMenuBarWorkWithControl() {
        var done: [String] = []
        StartMenuKeys.install([.Q: { done.append("quit") }, .M: { done.append("minimize") }, .W: { done.append("close") }], in: window)
        for (key, modifiers) in [(KeyboardKey.Q, DesktopKeyModifiers.meta), (.M, .meta), (.W, .meta), (.Q, []), (.W, []), (.Q, [.meta, .shift])] {
            sendKeyPress(key, modifiers, in: window)
        }
        XCTAssertEqual(done, ["quit", "minimize", "close"])
        let key = "interfaceScale" + (ProcessInfo.processInfo.environment["TG_ISOLATED_PROFILE"].map { "." + $0 } ?? "")
        let saved = UserDefaults.settings.object(forKey: key) as? Int
        let desktop = FastSettings.steppedScale(100, displayed: 100, step: 0)
        defer {
            FastSettings.interfaceScale = saved ?? desktop
            if saved == nil { UserDefaults.settings.removeObject(forKey: key) }
        }
        StartMenuKeys.install(in: window) { [weak window] in $0 === window ? 1.5 : 1 }
        let steps: [(Int, KeyboardKey, DesktopKeyModifiers, Int)] = [
            (100, .Equal, .meta, 110), (110, .Equal, [.meta, .shift], 125), (125, .Minus, .meta, 110), (110, .Zero, .meta, desktop),
            (100, .Minus, [], 100), (100, .Minus, .meta, 100), (0, .Equal, .meta, 175), (0, .Minus, .meta, 125), (0, .Zero, .meta, 0)]
        for (selected, key, modifiers, scale) in steps {
            FastSettings.interfaceScale = selected
            sendKeyPress(key, modifiers, in: window)
            XCTAssertEqual(FastSettings.interfaceScale, scale)
        }
    }

    func testTheTalkKeyOfARunningCallDoesNothingElse() {
        var done: [String] = [], talkKey: KeyboardShortcut? = KeyboardShortcut(.Q, .command)
        Shortcuts.shared.callKey = { talkKey }
        defer { Shortcuts.shared.callKey = { nil } }
        StartMenuKeys.install([.Q: { done.append("quit") }, .M: { done.append("minimize") }], in: window)
        window.onToggleFullScreen = { _ in done.append("full screen") }
        for key in [KeyboardKey.Q, .M] { sendKeyPress(key, .meta, in: window) }
        talkKey = KeyboardShortcut(.F11)
        sendKeyPress(.F11, in: window)
        XCTAssertEqual(done, ["minimize"])
        talkKey = nil
        for (key, modifiers) in [(KeyboardKey.Q, DesktopKeyModifiers.meta), (.F11, [])] { sendKeyPress(key, modifiers, in: window) }
        XCTAssertEqual(done, ["minimize", "quit", "full screen"])
    }

    func testF11TurnsFullScreenOncePerPressAndControlWClosesTheWindow() {
        var turns: [Bool] = []
        window.onToggleFullScreen = { turns.append($0) }
        StartMenuKeys.install([:], in: window)
        for isARepeat in [false, true, true, false] { sendKeyPress(.F11, isARepeat: isARepeat, in: window) }
        sendKeyPress(.W, .meta, isARepeat: true, in: window)
        XCTAssertTrue(window.isVisible)
        sendKeyPress(.W, .meta, in: window)
        XCTAssertEqual(turns + [window.isVisible], [true, false, false])
    }
}

import LoomSignalBridge
import PlatformServices
import Strings
@testable import TelegramStart
import InAppSettings
import XCTest

final class StartMenuKeysTests: XCTestCase {
    func testTheKeysOfTheMacMenuBarWorkWithControl() {
        let window = PortableWindow(size: CGSize(width: 400, height: 300))
        var done: [String] = []
        StartMenuKeys.install([.Q: { done.append("quit") }, .M: { done.append("minimize") }, .W: { done.append("close") }], in: window)
        window.makeKeyAndOrderFront(nil)
        for (key, modifiers) in [(KeyboardKey.Q, DesktopKeyModifiers.meta), (.M, .meta), (.W, .meta), (.Q, []), (.W, []), (.Q, [.meta, .shift])] {
            window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, keyPress: key.rawValue, modifiers: modifiers, location: .zero))
        }
        XCTAssertEqual(done, ["quit", "minimize", "close"])
        let chosen = FastSettings.interfaceScale
        defer { FastSettings.interfaceScale = chosen }
        FastSettings.interfaceScale = 100
        StartMenuKeys.install(in: window)
        for (key, modifiers, scale) in [(KeyboardKey.Equal, DesktopKeyModifiers.meta, 110), (.Equal, [.meta, .shift], 125), (.Minus, .meta, 110), (.Zero, .meta, 100), (.Minus, [], 100)] {
            window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, keyPress: key.rawValue, modifiers: modifiers, location: .zero))
            XCTAssertEqual(FastSettings.interfaceScale, scale)
        }
    }

    func testF11TurnsFullScreenOnAndOffOncePerPress() {
        let window = PortableWindow(size: CGSize(width: 400, height: 300))
        var turns: [Bool] = []
        window.onToggleFullScreen = { turns.append($0) }
        StartMenuKeys.install([:], in: window)
        window.makeKeyAndOrderFront(nil)
        for isARepeat in [false, true, true, false] {
            window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, isARepeat: isARepeat, keyPress: KeyboardKey.F11.rawValue, location: .zero))
        }
        XCTAssertEqual(turns, [true, false])
    }
}

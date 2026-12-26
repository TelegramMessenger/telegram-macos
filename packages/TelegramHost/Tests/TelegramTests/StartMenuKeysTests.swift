import LoomSignalBridge
import PlatformServices
import Strings
@testable import TelegramStart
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
    }
}

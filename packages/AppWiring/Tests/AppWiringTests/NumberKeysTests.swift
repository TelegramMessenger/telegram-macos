@testable import AppWiring
import InputDataUI
import LoomUI
import PlatformServices
import Strings
import XCTest

final class NumberKeysTests: XCTestCase {
    func testAccountAndChatNumbersHaveTheirOwnKeys() {
        let window = PortableWindow(size: CGSize(width: 900, height: 640))
        let owner = NSObject()
        var chats: [Int] = [], accounts: [Int] = []
        installNumberKeys(in: window, for: owner, openChat: { index, _ in chats.append(index) }, switchAccount: { accounts.append($0) })
        window.makeKeyAndOrderFront(nil)
        func press(_ key: KeyboardKey, _ modifiers: DesktopKeyModifiers) {
            window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, keyPress: key.rawValue, modifiers: modifiers, location: .zero))
        }
        #if os(macOS)
        press(.Two, .control)
        press(.Three, .meta)
        #else
        press(.Two, [.meta, .shift])
        press(.Three, .meta)
        #endif
        XCTAssertEqual(accounts, [1])
        XCTAssertEqual(chats, [2])
        window.removeAllHandlers(for: owner)
        window.orderOut(nil)
    }
}

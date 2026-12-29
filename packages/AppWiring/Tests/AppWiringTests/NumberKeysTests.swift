@testable import AppWiring
import InputDataUI
import LoomUI
import PlatformServices
import Strings
import XCTest

func pressNumber(_ key: KeyboardKey, in window: PortableWindow, account: Bool) {
    #if os(macOS)
    let modifiers: DesktopKeyModifiers = account ? .control : .meta
    #else
    let modifiers: DesktopKeyModifiers = account ? [.meta, .shift] : .meta
    #endif
    window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, keyPress: key.rawValue, modifiers: modifiers, location: .zero))
}

final class NumberKeysTests: XCTestCase {
    func testAccountAndChatNumbersHaveTheirOwnKeys() {
        let window = PortableWindow(size: CGSize(width: 900, height: 640))
        let owner = NSObject()
        var chats: [Int] = [], accounts: [Int] = []
        installNumberKeys(in: window, for: owner, openChat: { index, _ in chats.append(index) }, switchAccount: { accounts.append($0) })
        window.makeKeyAndOrderFront(nil)
        pressNumber(.Two, in: window, account: true)
        pressNumber(.Three, in: window, account: false)
        XCTAssertEqual(accounts, [1])
        XCTAssertEqual(chats, [2])
        window.removeAllHandlers(for: owner)
        window.orderOut(nil)
    }
}

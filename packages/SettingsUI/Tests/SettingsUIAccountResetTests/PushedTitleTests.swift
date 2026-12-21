import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import SettingsUI

final class PushedTitleTests: XCTestCase {
    func testANewProxyIsTitledByItsTypeBeforeAnythingChanges() throws {
        UITestBootstrap.install()
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        for (kind, title) in [("socks5", "ProxySettings.Socks5"), ("mtp", "ProxySettings.MTP"), ("web", "ProxySettings.WEB")] {
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("proxy.preview") { _, _, update in
                update(["qr": ""])
                return {}
            }
            let source = try XCTUnwrap(LoomScreenRegistry.bundledProxyEditor)
            let screen = try XCTUnwrap(LoomScreens.make(source, environment: environment, account: nil, state: ["kind": .string(kind)], libraries: libraries) as? LoomScreenController)
            _ = screen.view
            XCTAssertEqual(screen.defaultBarTitle, title)
        }
    }

    func testTheHiddenChatsPhraseScreenIsTitledByWhatItDoes() throws {
        UITestBootstrap.install()
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        for (change, title) in [(false, "HiddenChats.Phrase.Title"), (true, "HiddenChats.Phrase.ChangeTitle")] {
            let screen = try LoomScreenController(settingsLoomScreen("hiddenchats.phrase"), environment: environment)
            screen.set("change", .bool(change))
            screen.libraries = LoomTelegramLibraries.registry()
            _ = screen.view
            XCTAssertEqual(screen.defaultBarTitle, title)
        }
    }

    func testTheHiddenChatsPhraseFieldTakesTheKeyboardOnceThePushEnded() throws {
        UITestBootstrap.install()
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let screen = try LoomScreenController(settingsLoomScreen("hiddenchats.phrase"), environment: environment)
        let libraries = LoomTelegramLibraries.registry()
        var focused: [Bool] = []
        libraries.implementAction("ui.focus") { args, call in
            focused.append((call.origin as? LoomView)?.focusField(id: args[0].text) == true)
        }
        screen.libraries = libraries
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        screen._frameRect = NSRect(x: 0, y: 0, width: 400, height: 600)
        window.contentView?.addSubview(screen.view)
        screen.viewWillAppear(true)
        XCTAssertEqual(focused, [])
        screen.viewDidAppear(true)
        XCTAssertEqual(focused, [true])
        XCTAssertEqual(screen.loomView?.focusedFieldId, "phrase")
        screen.viewWillDisappear(true)
        screen.viewDidDisappear(true)
        screen.viewWillAppear(true)
        screen.viewDidAppear(true)
        XCTAssertEqual(focused, [true])
    }
}

private extension LoomScreenRegistry {
    static var bundledProxyEditor: LoomScreenSource? {
        ProxyLoomScreens.register()
        defer { unregister("proxy.edit") }
        return entry("proxy.edit")?.source
    }
}

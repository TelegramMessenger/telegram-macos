import Foundation
import LoomSignalBridge
import PlatformServices
@testable import TelegramStart
import XCTest

final class StartClosingTests: XCTestCase {
    func testAnOldProfileClosesToTheTrayAndEachChoiceSetsWhatTheCloseButtonDoes() {
        let before = UserDefaults.settings.object(forKey: "closeAction"), window = PortableWindow(size: CGSize(width: 400, height: 300))
        defer { before.map { UserDefaults.settings.set($0, forKey: "closeAction") } ?? UserDefaults.settings.removeObject(forKey: "closeAction") }
        UserDefaults.settings.removeObject(forKey: "closeAction")
        var stays: [Bool] = [], hidden = 0
        let closing = StartClosing(window, staysInTray: { stays.append($0) }, hide: { hidden += 1 })
        XCTAssertEqual(stays, [true])
        XCTAssertNil(window.closeInterceptor)
        for (action, stay, minimizes) in [(PlatformCloseAction.minimize, false, true), (.quit, false, false), (.tray, true, false)] {
            PlatformCloseAction.current = action
            closing.apply()
            XCTAssertEqual(stays.last, stay, action.rawValue)
            XCTAssertEqual(window.closeInterceptor != nil, minimizes, action.rawValue)
        }
        PlatformCloseAction.current = .minimize
        closing.apply()
        XCTAssertEqual(window.closeInterceptor?(), true, "the window stays")
        XCTAssertEqual(hidden, 1)
        UserDefaults.settings.set("minimise", forKey: "closeAction")
        XCTAssertEqual(PlatformCloseAction.current, .tray, "an unknown word is today's behaviour")
    }

    func testAnInterceptorOfAnotherScreenStays() {
        let before = UserDefaults.settings.object(forKey: "closeAction"), window = PortableWindow(size: CGSize(width: 400, height: 300))
        defer { before.map { UserDefaults.settings.set($0, forKey: "closeAction") } ?? UserDefaults.settings.removeObject(forKey: "closeAction") }
        UserDefaults.settings.removeObject(forKey: "closeAction")
        let closing = StartClosing(window, staysInTray: { _ in }, hide: { XCTFail("hidden") })
        var asked = 0
        window.closeInterceptor = { asked += 1; return true }
        for action in [PlatformCloseAction.tray, .quit, .minimize, .tray] {
            PlatformCloseAction.current = action
            closing.apply()
            XCTAssertEqual(window.closeInterceptor?(), true, action.rawValue)
        }
        XCTAssertEqual(asked, 4)
    }
}

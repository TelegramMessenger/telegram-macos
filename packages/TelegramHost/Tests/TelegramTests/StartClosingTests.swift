import Foundation
import LoomSignalBridge
import PlatformServices
import TelegramUtils
@testable import TelegramStart
import XCTest

final class StartClosingTests: XCTestCase {
    private let window = PortableWindow(size: CGSize(width: 400, height: 300)), before = UserDefaults.settings.object(forKey: "closeAction"), asking = AppQuit.asking

    override func setUp() { UserDefaults.settings.removeObject(forKey: "closeAction") }
    override func tearDown() {
        before.map { UserDefaults.settings.set($0, forKey: "closeAction") } ?? UserDefaults.settings.removeObject(forKey: "closeAction")
        AppQuit.asking = asking
    }
    func testEachChoiceSetsWhatTheCloseButtonDoesAndTheAppAsksBeforeItEnds() {
        var stays: [Bool] = [], hidden = 0, asked = 0, leaves = true
        AppQuit.asking = { asked += 1; if leaves { $0() } }
        let closing = StartClosing(window, staysInTray: { stays.append($0) }, hide: { hidden += 1 })
        XCTAssertEqual(stays, [true], "an old profile closes to the tray")
        for (action, stay, minimized) in [(PlatformCloseAction.minimize, false, 1), (.quit, false, 0), (.tray, true, 0)] {
            PlatformCloseAction.current = action; closing.apply()
            (hidden, asked) = (0, 0)
            XCTAssertEqual(stays.last, stay, action.rawValue)
            for mayLeave in [true, false] {
                leaves = mayLeave
                XCTAssertEqual(window.closeInterceptor?(), action == .minimize || !leaves, action.rawValue)
            }
            XCTAssertEqual([hidden, asked], [minimized * 2, 2 - minimized * 2], action.rawValue)
        }
        UserDefaults.settings.set("minimise", forKey: "closeAction")
        XCTAssertEqual(PlatformCloseAction.current, .tray, "an unknown word is today's behaviour")
    }
    func testAnInterceptorOfAnotherScreenStays() {
        let closing = StartClosing(window, staysInTray: { _ in }, hide: { XCTFail("hidden") })
        var asked = 0, resume: (() -> Void)?
        AppQuit.asking = { resume = $0 }
        XCTAssertEqual(window.closeInterceptor?(), true)
        window.closeInterceptor = { asked += 1; return true }
        resume?()
        XCTAssertEqual(asked, 1)
        asked = 0
        for action in [PlatformCloseAction.tray, .quit, .minimize, .tray] {
            PlatformCloseAction.current = action; closing.apply()
            XCTAssertEqual(window.closeInterceptor?(), true, action.rawValue)
        }
        XCTAssertEqual(asked, 4)
    }
}

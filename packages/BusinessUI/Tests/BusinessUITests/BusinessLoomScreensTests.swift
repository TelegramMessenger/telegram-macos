import Cocoa
import XCTest
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramCore
@testable import BusinessUI

final class BusinessLoomScreensTests: XCTestCase {
    private let screenIds = [
        "business.hours",
        "business.links",
        "business.timezones",
        "business.linkname",
        "business.hours.day",
        "business.quickreplyname",
        "business.location",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.businessOpenCustomChat)
        AppActions.unregister(.businessSelectChats)
        super.tearDown()
    }

    func testRegisterPopulatesBusinessScreensWithBundledDocuments() throws {
        BusinessLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }

    func testBusinessLocationRequiresAnAccount() throws {
        BusinessLoomScreens.register()
        let entry = try XCTUnwrap(LoomScreenRegistry.entry("business.location"))
        XCTAssertTrue(entry.requiresAccount)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        XCTAssertNil(LoomScreens.controller("business.location", environment: environment, account: nil))
    }

    func testQuickReplyShortcutLimitCountsCharactersNotBytes() {
        XCTAssertTrue(BusinessCustomChats.acceptsQuickReplyShortcut(String(repeating: "\u{3042}", count: 40)))
        XCTAssertFalse(BusinessCustomChats.acceptsQuickReplyShortcut(String(repeating: "a", count: 41)))
        XCTAssertFalse(BusinessCustomChats.acceptsQuickReplyShortcut(""))
    }

    func testBusinessAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(ChatMode, ChatInitialAction?), Void>.businessOpenCustomChat.name, "business.openCustomChat")
        XCTAssertEqual(AppAction<BusinessSelectChatsRequest, Void>.businessSelectChats.name, "business.selectChats")
        AppActions.register(.businessOpenCustomChat) { _, _ in }
        AppActions.register(.businessSelectChats) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.businessOpenCustomChat))
        XCTAssertTrue(AppActions.isRegistered(.businessSelectChats))
    }
}

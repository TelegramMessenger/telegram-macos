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
        AppActions.unregister(.businessMakeStickerPreviewView)
        AppActions.unregister(.businessMakeStickerPicker)
        AppActions.unregister(.businessOpenCustomChat)
        AppActions.unregister(.businessShareLink)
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

    func testBusinessLocationRegistersAccountBackedMediaConfiguration() throws {
        BusinessLoomScreens.register()
        let entry = try XCTUnwrap(LoomScreenRegistry.entry("business.location"))
        XCTAssertTrue(entry.requiresAccount)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let config = try XCTUnwrap(entry.makeConfiguration?(environment, nil, LoomScreenArguments()))
        XCTAssertNotNil(config.media)
        XCTAssertNil(LoomScreens.controller("business.location", environment: environment, account: nil))
    }

    func testBusinessAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<NSRect, BusinessStickerPreviewView>.businessMakeStickerPreviewView.name, "business.makeStickerPreviewView")
        XCTAssertEqual(AppAction<(TelegramMediaFile) -> Void, BusinessStickerPicker>.businessMakeStickerPicker.name, "business.makeStickerPicker")
        XCTAssertEqual(AppAction<(ChatMode, ChatInitialAction?), Void>.businessOpenCustomChat.name, "business.openCustomChat")
        XCTAssertEqual(AppAction<String, Void>.businessShareLink.name, "business.shareLink")
        XCTAssertEqual(AppAction<BusinessSelectChatsRequest, Void>.businessSelectChats.name, "business.selectChats")
        AppActions.register(.businessOpenCustomChat) { _, _ in }
        AppActions.register(.businessShareLink) { _, _ in }
        AppActions.register(.businessSelectChats) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.businessOpenCustomChat))
        XCTAssertTrue(AppActions.isRegistered(.businessShareLink))
        XCTAssertTrue(AppActions.isRegistered(.businessSelectChats))
    }
}

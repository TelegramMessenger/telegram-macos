import XCTest
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
@testable import MonetizationUI

final class MonetizationLoomScreensTests: XCTestCase {
    private let screenIds = [
        "monetization.withdraw",
        "monetization.revenue",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.monetizationFormatPhoneNumber)
        AppActions.unregister(.monetizationAdMenuItems)
        super.tearDown()
    }

    func testRegisterPopulatesMonetizationScreensWithBundledDocuments() throws {
        MonetizationLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            XCTAssertTrue(entry.requiresAccount, id)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }

    func testMonetizationRevenueAmountEntryReturnsModalMeta() throws {
        MonetizationLoomScreens.register()
        let entry = try XCTUnwrap(LoomScreenRegistry.entry("monetization.revenue"))
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        XCTAssertNil(LoomScreens.controller("monetization.revenue", environment: environment, account: nil))
        let config = try XCTUnwrap(entry.makeConfiguration?(environment, nil, LoomScreenArguments(state: ["amountEntry": .bool(true)])))
        XCTAssertEqual(config.meta["presentation"], .string("modal"))
        XCTAssertEqual(config.meta["header"], .bool(false))
        XCTAssertEqual(config.meta["returnKey"], .string("primary"))
        XCTAssertEqual(config.meta["analytics"], .string("peer_info.stars_balance.withdraw"))
        XCTAssertNil(entry.makeConfiguration?(environment, nil, LoomScreenArguments()))
    }

    func testMonetizationAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<String, String>.monetizationFormatPhoneNumber.name, "monetization.formatPhoneNumber")
        XCTAssertEqual(AppAction<(Message, any ChatInteractionProtocol), Signal<[ContextMenuItem], NoError>>.monetizationAdMenuItems.name, "monetization.adMenuItems")
        AppActions.register(.monetizationFormatPhoneNumber) { _, number in number }
        AppActions.register(.monetizationAdMenuItems) { _, _ in .single([]) }
        XCTAssertTrue(AppActions.isRegistered(.monetizationFormatPhoneNumber))
        XCTAssertTrue(AppActions.isRegistered(.monetizationAdMenuItems))
    }
}

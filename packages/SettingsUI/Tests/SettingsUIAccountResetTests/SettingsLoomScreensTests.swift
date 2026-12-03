import XCTest
import InputDataUI
import LoomCore
@testable import SettingsUI

final class SettingsLoomScreensTests: XCTestCase {
    private let screenIds = [
        "settings.privacy",
        "settings.blocked",
        "settings.developer",
        "settings.general",
        "settings.language",
        "settings.litemode",
        "settings.lockdown",
        "settings.logout",
        "settings.notifications",
        "settings.notificationsound",
        "settings.personalchannel",
        "settings.reactionnotifications",
        "settings.username",
        "settings.archive",
        "settings.privacy.messages",
        "settings.privacy.messages.price",
        "settings.newtheme",
        "settings.language.suggestion",
        "settings.themepreview",
        "settings.cancelreset",
        "settings.languagepreview",
        "settings.twostep",
        "settings.notificationcategory",
        "settings.notificationexception",
        "settings.chatautodelete",
        "settings.editAccountInfo",
        "settings.autonight",
        "settings.about",
        "settings.appupdate",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesAllSettingsScreensWithBundledDocuments() throws {
        SettingsLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            XCTAssertNotNil(entry.source.bundledSource, id)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }
}

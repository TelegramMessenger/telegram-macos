import XCTest
import AppKit
import TelegramTheme
import LoomAppKit; import Colors
import LoomCore
@testable import SettingsUI

final class SettingsRootImagesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func served(_ key: String, bots: [String: CGImage] = [:]) -> CGImage? {
        let images = SettingsRootImages(fallback: nil)
        images.setBotIcons(bots)
        var result: CGImage?
        _ = images.loadImage("settingsRoot:0:\(key)", size: CGSize(width: 24, height: 24), scale: 2, update: { image, _ in result = image })
        return result
    }

    func testABotPictureIsServedAsItWasDecodedAndLeavesWithItsBot() throws {
        let picture = try XCTUnwrap(TelegramThemeHooks.shared.image(.iconSettingsBotCap).precomposed())
        XCTAssertTrue(served("bot:7:file", bots: ["bot:7:file": picture]) === picture)
        XCTAssertNil(served("bot:7:file"))
    }

    func testInterfaceIconsComeFromTheThemeAndNotFromHere() {
        for key in ["newBadge", "newBadgeAccent", "settingsGeneral", "settingsGeneralActive", "settingsPremium", "account_add_account", "headerNext",
                    "money", "profileColor", "notificationsDenied", "giftMask", "bot:cap"] {
            XCTAssertNil(served(key), key)
        }
    }
}

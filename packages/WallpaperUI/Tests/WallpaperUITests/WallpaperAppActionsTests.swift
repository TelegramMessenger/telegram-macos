import XCTest
import TelegramContext
@testable import WallpaperUI

final class WallpaperAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.wallpaperShareLink)
        AppActions.unregister(.wallpaperPremiumConfiguration)
        super.tearDown()
    }

    func testWallpaperAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<String, Void>.wallpaperShareLink.name, "wallpaper.shareLink")
        XCTAssertEqual(AppAction<Void, any WallpaperPremiumConfiguration>.wallpaperPremiumConfiguration.name, "wallpaper.premiumConfiguration")
        AppActions.register(.wallpaperShareLink) { _, _ in }
        AppActions.register(.wallpaperPremiumConfiguration) { _, _ in WallpaperPlaceholderPremiumConfiguration() }
        XCTAssertTrue(AppActions.isRegistered(.wallpaperShareLink))
        XCTAssertTrue(AppActions.isRegistered(.wallpaperPremiumConfiguration))
    }
}

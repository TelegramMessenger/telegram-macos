import XCTest
@testable import Localization

final class EnglishCatalogTests: XCTestCase {
    func testShareExtensionResolvesItsContainingApp() {
        let appex = URL(fileURLWithPath: "/Applications/Telegram.app/Contents/PlugIns/TelegramShare.appex")
        XCTAssertEqual(containingAppBundleURL(of: appex)?.path, "/Applications/Telegram.app")
    }

    func testAppAndLooseExtensionHaveNoContainingApp() {
        XCTAssertNil(containingAppBundleURL(of: URL(fileURLWithPath: "/Applications/Telegram.app")))
        XCTAssertNil(containingAppBundleURL(of: URL(fileURLWithPath: "/tmp/TelegramShare.appex")))
    }
}

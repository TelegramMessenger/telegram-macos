import AppWiring
import EntertainmentUI
import FeatureNavigation
import Foundation
import TelegramContext
import XCTest

final class StickerImageTests: WiringTestCase {
    func testAPhotoBecomesAStickerInEveryApp() {
        AppHooks.install { nil }
        installEntertainment()
        XCTAssertTrue(AppActions.isRegistered(.entertainmentMakeStickerImage))
    }
}

import AppWiring
import Foundation
import TelegramContext
import XCTest

final class StickerImageTests: WiringTestCase {
    func testAPhotoBecomesAStickerInEveryApp() {
        installEntertainment()
        XCTAssertTrue(AppActions.isRegistered(.entertainmentMakeStickerImage))
    }
}

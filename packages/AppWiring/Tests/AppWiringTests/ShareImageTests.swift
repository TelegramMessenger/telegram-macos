import AppWiring
import EntertainmentUI
import FeatureNavigation
import Foundation
import QrStudioUI
import TelegramContext
import XCTest

final class ShareImageTests: WiringTestCase {
    func testAQrCodeIsSharedWithItsLink() throws {
        let share = ShareImageObject(try account(), .qrCode(path: "/code.jpg", link: "https://t.me/ada"))
        XCTAssertTrue(share.hasLink)
        XCTAssertEqual(share.initialComment, "")
        XCTAssertNil(share.previewImage)
    }

    func testAPostStartsWithItsCaptionAndTheChosenChat() throws {
        let context = try account()
        let share = ShareImageObject(context, .post(image: nil, preview: nil, caption: "Hello"), selected: context.peerId)
        XCTAssertFalse(share.hasLink)
        XCTAssertEqual(share.initialComment, "Hello")
        XCTAssertEqual(share.defaultSelectedIds, [context.peerId])
    }

    func testAPhotoBecomesAStickerAndAQrCodeIsSharedInEveryApp() {
        AppHooks.install { nil }
        installEntertainment { _, _, _, _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.entertainmentMakeStickerImage))
        XCTAssertTrue(AppActions.isRegistered(.qrStudioShareImage))
    }
}

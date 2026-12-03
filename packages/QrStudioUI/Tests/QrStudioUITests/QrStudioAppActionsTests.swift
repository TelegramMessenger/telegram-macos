import Cocoa
import XCTest
import TelegramContext
import TelegramCore
import TelegramTheme
@testable import QrStudioUI

final class QrStudioAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.qrStudioOpenPremium)
        AppActions.unregister(.qrStudioOpenGiftShop)
        AppActions.unregister(.qrStudioShareImage)
        AppActions.unregister(.qrStudioMakeEmojiPicker)
        super.tearDown()
    }

    func testQrStudioAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<Void, Void>.qrStudioOpenPremium.name, "qrStudio.openPremium")
        XCTAssertEqual(AppAction<Void, Void>.qrStudioOpenGiftShop.name, "qrStudio.openGiftShop")
        XCTAssertEqual(AppAction<(String, String, NSWindow), Void>.qrStudioShareImage.name, "qrStudio.shareImage")
        XCTAssertEqual(AppAction<(TelegramPresentationTheme, (String) -> Bool, (TelegramMediaFile?, String?) -> Void), QrStudioEmojiPicker?>.qrStudioMakeEmojiPicker.name, "qrStudio.makeEmojiPicker")
        AppActions.register(.qrStudioOpenPremium) { _, _ in }
        AppActions.register(.qrStudioOpenGiftShop) { _, _ in }
        AppActions.register(.qrStudioShareImage) { _, _ in }
        AppActions.register(.qrStudioMakeEmojiPicker) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.qrStudioOpenPremium))
        XCTAssertTrue(AppActions.isRegistered(.qrStudioOpenGiftShop))
        XCTAssertTrue(AppActions.isRegistered(.qrStudioShareImage))
        XCTAssertTrue(AppActions.isRegistered(.qrStudioMakeEmojiPicker))
    }
}

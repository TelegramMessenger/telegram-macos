import PlatformServices
import XCTest
import TelegramContext
import TelegramCore
import TelegramTheme
@testable import QrStudioUI

final class QrStudioAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.qrStudioShareImage)
        AppActions.unregister(.qrStudioMakeEmojiPicker)
        super.tearDown()
    }

    func testQrStudioAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(String, String, PlatformWindow), Void>.qrStudioShareImage.name, "qrStudio.shareImage")
        XCTAssertEqual(AppAction<(TelegramPresentationTheme, (String) -> Bool, (TelegramMediaFile?, String?) -> Void), QrStudioEmojiPicker?>.qrStudioMakeEmojiPicker.name, "qrStudio.makeEmojiPicker")
        AppActions.register(.qrStudioShareImage) { _, _ in }
        AppActions.register(.qrStudioMakeEmojiPicker) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.qrStudioShareImage))
        XCTAssertTrue(AppActions.isRegistered(.qrStudioMakeEmojiPicker))
    }
}

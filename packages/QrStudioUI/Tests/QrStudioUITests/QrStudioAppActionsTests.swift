import XCTest
import TelegramContext
import TelegramCore
import TelegramTheme
@testable import QrStudioUI

final class QrStudioAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.qrStudioMakeEmojiPicker)
        super.tearDown()
    }

    func testQrStudioAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(TelegramPresentationTheme, (String) -> Bool, (TelegramMediaFile?, String?) -> Void), QrStudioEmojiPicker?>.qrStudioMakeEmojiPicker.name, "qrStudio.makeEmojiPicker")
        AppActions.register(.qrStudioMakeEmojiPicker) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.qrStudioMakeEmojiPicker))
    }
}

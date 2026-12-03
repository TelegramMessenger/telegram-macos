import XCTest
import AppAnalytics
import TGUIKit
import TelegramContext
import TelegramCore
@testable import TranslateUI

final class TranslateAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.translateShowAboutCocoonModal)
        AppActions.unregister(.translateShareLink)
        AppActions.unregister(.translateFollowResolvedName)
        AppActions.unregister(.translateShowStyleEmojiPicker)
        super.tearDown()
    }

    func testTranslateAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<AnalyticsContext, Void>.translateShowAboutCocoonModal.name, "translate.showAboutCocoonModal")
        XCTAssertEqual(AppAction<(String, AnalyticsContext), Void>.translateShareLink.name, "translate.shareLink")
        XCTAssertEqual(AppAction<(String, String, AnalyticsContext), Void>.translateFollowResolvedName.name, "translate.followResolvedName")
        XCTAssertEqual(AppAction<(Control, AnalyticsContext, (TelegramMediaFile) -> Void), Void>.translateShowStyleEmojiPicker.name, "translate.showStyleEmojiPicker")
        AppActions.register(.translateShowAboutCocoonModal) { _, _ in }
        AppActions.register(.translateShareLink) { _, _ in }
        AppActions.register(.translateFollowResolvedName) { _, _ in }
        AppActions.register(.translateShowStyleEmojiPicker) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.translateShowAboutCocoonModal))
        XCTAssertTrue(AppActions.isRegistered(.translateShareLink))
        XCTAssertTrue(AppActions.isRegistered(.translateFollowResolvedName))
        XCTAssertTrue(AppActions.isRegistered(.translateShowStyleEmojiPicker))
    }
}

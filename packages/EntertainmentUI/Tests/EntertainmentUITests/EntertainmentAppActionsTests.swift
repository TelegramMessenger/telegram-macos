import Cocoa
import XCTest
import AppAnalytics
import ChatModeTypes
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils
@testable import EntertainmentUI

final class EntertainmentAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.entertainmentShareLink)
        AppActions.unregister(.entertainmentMakeChatInteraction)
        AppActions.unregister(.entertainmentCurrentChatInteraction)
        AppActions.unregister(.entertainmentInputSource)
        AppActions.unregister(.entertainmentMakeStickerPackPreview)
        AppActions.unregister(.entertainmentMakeStickerImage)
        AppActions.unregister(.entertainmentOpenStickersBot)
        super.tearDown()
    }

    func testEntertainmentAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(String, AnalyticsContext), Void>.entertainmentShareLink.name, "entertainment.shareLink")
        XCTAssertEqual(AppAction<PeerId, any ChatInteractionProtocol>.entertainmentMakeChatInteraction.name, "entertainment.makeChatInteraction")
        XCTAssertEqual(AppAction<Void, (any ChatInteractionProtocol)?>.entertainmentCurrentChatInteraction.name, "entertainment.currentChatInteraction")
        XCTAssertEqual(AppAction<Void, InputSources>.entertainmentInputSource.name, "entertainment.inputSource")
        XCTAssertEqual(AppAction<(PeerId?, [EntertainmentStickerPackPreviewSource]), ModalViewController?>.entertainmentMakeStickerPackPreview.name, "entertainment.makeStickerPackPreview")
        XCTAssertEqual(AppAction<(Window, AnalyticsContext, AnalyticsStickerJourney?, ((EntertainmentStickerImage, @escaping () -> Void) -> [ContextMenuItem])?, (EntertainmentStickerImage) -> Void), Void>.entertainmentMakeStickerImage.name, "entertainment.makeStickerImage")
        XCTAssertEqual(AppAction<AnalyticsContext?, Void>.entertainmentOpenStickersBot.name, "entertainment.openStickersBot")
        AppActions.register(.entertainmentShareLink) { _, _ in }
        AppActions.register(.entertainmentCurrentChatInteraction) { _, _ in nil }
        AppActions.register(.entertainmentMakeStickerPackPreview) { _, _ in nil }
        AppActions.register(.entertainmentMakeStickerImage) { _, _ in }
        AppActions.register(.entertainmentOpenStickersBot) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.entertainmentShareLink))
        XCTAssertTrue(AppActions.isRegistered(.entertainmentCurrentChatInteraction))
        XCTAssertTrue(AppActions.isRegistered(.entertainmentMakeStickerPackPreview))
        XCTAssertTrue(AppActions.isRegistered(.entertainmentMakeStickerImage))
        XCTAssertTrue(AppActions.isRegistered(.entertainmentOpenStickersBot))
    }
}

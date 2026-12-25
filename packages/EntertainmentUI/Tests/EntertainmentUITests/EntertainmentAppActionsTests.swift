import XCTest
import AppAnalytics
import ChatModeTypes
import Postbox
import Colors; import LoomUI; import PlatformServices
import TelegramContext
import TelegramCore
import TelegramUtils
@testable import EntertainmentUI

final class EntertainmentAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.entertainmentMakeChatInteraction)
        AppActions.unregister(.entertainmentMakeStickerImage)
        super.tearDown()
    }

    func testEntertainmentAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<PeerId, any ChatInteractionProtocol>.entertainmentMakeChatInteraction.name, "entertainment.makeChatInteraction")
        XCTAssertEqual(AppAction<(PlatformWindow, AnalyticsContext, AnalyticsStickerJourney?, ((EntertainmentStickerImage, @escaping () -> Void) -> [ContextMenuItem])?, (EntertainmentStickerImage) -> Void), Void>.entertainmentMakeStickerImage.name, "entertainment.makeStickerImage")
        AppActions.register(.entertainmentMakeStickerImage) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.entertainmentMakeStickerImage))
    }
}

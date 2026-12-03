import XCTest
import AppAnalytics
import ChatModeTypes
import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import PremiumUI

final class PremiumAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.premiumOpenChat)
        AppActions.unregister(.premiumApplyMessageEntities)
        AppActions.unregister(.premiumShowStickerPackPreview)
        AppActions.unregister(.premiumOpenBusinessFeature)
        AppActions.unregister(.premiumPreloadVideo)
        AppActions.unregister(.premiumOpenLink)
        super.tearDown()
    }

    func testPremiumAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(PeerId, ChatInitialAction?, AnalyticsContext), Void>.premiumOpenChat.name, "premium.openChat")
        XCTAssertEqual(AppAction<([MessageTextEntity], String, CGFloat, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, NSColor?, Bool, Bool), NSAttributedString>.premiumApplyMessageEntities.name, "premium.applyMessageEntities")
        XCTAssertEqual(AppAction<(String, AnalyticsContext), Void>.premiumShowStickerPackPreview.name, "premium.showStickerPackPreview")
        XCTAssertEqual(AppAction<(PremiumValue, AnalyticsContext), Void>.premiumOpenBusinessFeature.name, "premium.openBusinessFeature")
        XCTAssertEqual(AppAction<TelegramMediaFile, Signal<Never, NoError>>.premiumPreloadVideo.name, "premium.preloadVideo")
        XCTAssertEqual(AppAction<(String, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, AnalyticsContext), Void>.premiumOpenLink.name, "premium.openLink")
        AppActions.register(.premiumOpenChat) { _, _ in }
        AppActions.register(.premiumApplyMessageEntities) { _, _ in NSAttributedString() }
        AppActions.register(.premiumShowStickerPackPreview) { _, _ in }
        AppActions.register(.premiumOpenBusinessFeature) { _, _ in }
        AppActions.register(.premiumPreloadVideo) { _, _ in .complete() }
        AppActions.register(.premiumOpenLink) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.premiumOpenChat))
        XCTAssertTrue(AppActions.isRegistered(.premiumApplyMessageEntities))
        XCTAssertTrue(AppActions.isRegistered(.premiumShowStickerPackPreview))
        XCTAssertTrue(AppActions.isRegistered(.premiumOpenBusinessFeature))
        XCTAssertTrue(AppActions.isRegistered(.premiumPreloadVideo))
        XCTAssertTrue(AppActions.isRegistered(.premiumOpenLink))
    }
}

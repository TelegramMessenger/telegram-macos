import XCTest
import AppAnalytics
import ChatModeTypes
import InAppSettings
import FeatureNavigation
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import PremiumUI

final class PremiumAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.premiumOpenBusinessFeature)
        AppActions.unregister(.premiumPreloadVideo)
        super.tearDown()
    }

    func testLimitPreservesUploadSize() {
        for size in [nil, 123] as [Int?] {
            guard case let .uploadFile(result) = PremiumLimitKind.uploadFile(size) else {
                return XCTFail("Expected upload limit")
            }
            XCTAssertEqual(result, size)
        }
        XCTAssertEqual(PremiumLimitKind.publicLink.eventSource, .double_limits(.channels_public))
    }

    func testPremiumAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(PremiumValue, AnalyticsContext), Void>.premiumOpenBusinessFeature.name, "premium.openBusinessFeature")
        XCTAssertEqual(AppAction<TelegramMediaFile, Signal<Never, NoError>>.premiumPreloadVideo.name, "premium.preloadVideo")
        AppActions.register(.premiumOpenBusinessFeature) { _, _ in }
        AppActions.register(.premiumPreloadVideo) { _, _ in .complete() }
        XCTAssertTrue(AppActions.isRegistered(.premiumOpenBusinessFeature))
        XCTAssertTrue(AppActions.isRegistered(.premiumPreloadVideo))
    }
}

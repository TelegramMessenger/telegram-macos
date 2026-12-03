import XCTest
import AppAnalytics
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TGUIKit
import TelegramContext
@testable import StatisticsUI

final class StatisticsLoomScreensTests: XCTestCase {
    private let screenIds = [
        "channel.booststats",
        "stats.sections",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.statisticsMakeStarMonetizationController)
        AppActions.unregister(.statisticsOpenPeerInfo)
        AppActions.unregister(.statisticsOpenMessage)
        AppActions.unregister(.statisticsShowStory)
        AppActions.unregister(.statisticsShareLink)
        AppActions.unregister(.statisticsOpenGiftSlug)
        super.tearDown()
    }

    func testRegisterPopulatesStatisticsScreensWithBundledDocuments() throws {
        StatisticsLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            XCTAssertTrue(entry.requiresAccount, id)
            if id == "stats.sections" {
                XCTAssertNotNil(entry.makeConfiguration)
            }
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }

    func testStatsSectionsRequiresAccount() {
        StatisticsLoomScreens.register()
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        XCTAssertNil(LoomScreens.controller("stats.sections", environment: environment, account: nil))
    }

    func testStatisticsAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<PeerId, ViewController?>.statisticsMakeStarMonetizationController.name, "statistics.makeStarMonetizationController")
        XCTAssertEqual(AppAction<(PeerId, AnalyticsContext?), Void>.statisticsOpenPeerInfo.name, "statistics.openPeerInfo")
        XCTAssertEqual(AppAction<(MessageId, AnalyticsContext), Void>.statisticsOpenMessage.name, "statistics.openMessage")
        XCTAssertEqual(AppAction<(PeerId, Int32, AnalyticsContext), Void>.statisticsShowStory.name, "statistics.showStory")
        XCTAssertEqual(AppAction<String, Void>.statisticsShareLink.name, "statistics.shareLink")
        XCTAssertEqual(AppAction<String, Void>.statisticsOpenGiftSlug.name, "statistics.openGiftSlug")
        AppActions.register(.statisticsMakeStarMonetizationController) { _, _ in nil }
        AppActions.register(.statisticsOpenPeerInfo) { _, _ in }
        AppActions.register(.statisticsOpenMessage) { _, _ in }
        AppActions.register(.statisticsShowStory) { _, _ in }
        AppActions.register(.statisticsShareLink) { _, _ in }
        AppActions.register(.statisticsOpenGiftSlug) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.statisticsMakeStarMonetizationController))
        XCTAssertTrue(AppActions.isRegistered(.statisticsOpenPeerInfo))
        XCTAssertTrue(AppActions.isRegistered(.statisticsOpenMessage))
        XCTAssertTrue(AppActions.isRegistered(.statisticsShowStory))
        XCTAssertTrue(AppActions.isRegistered(.statisticsShareLink))
        XCTAssertTrue(AppActions.isRegistered(.statisticsOpenGiftSlug))
    }
}

import Foundation
import XCTest
import AppAnalytics
import SwiftSignalKit
import LoomCore
import LoomUI
import PlatformServices; import Colors
import TelegramContext
import TelegramCore
import TelegramTheme
import FeatureNavigation
import InputDataUI

final class FeatureNavigationAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.featureShowPremiumLimit)
        AppActions.unregister(.featureShowInactiveChannels)
        AppActions.unregister(.featureReportContent)
        AppActions.unregister(.featureReportAd)
        AppActions.unregister(.featureBringMiniAppsToFront)
        AppActions.unregister(.featureOpenMainMiniApp)
        AppActions.unregister(.featureHasOpenMiniApps)
        AppActions.unregister(.featureConfirmLockdownChatExtendedSignal)
        AppActions.unregister(.featureMakeGroupCallAvatarMenuItem)
        AppActions.unregister(.featureFileSizeLimitExceed)
        AppActions.unregister(.featureShowFileLimit)
        AppActions.unregister(.featureShowCommunityView)
        AppActions.unregister(.featureCommunityViewSnapshot)
        AppActions.unregister(.featureShowMultigift)
        AppActions.unregister(.featurePreloadStoryMedia)
        AppActions.unregister(.featureShowStoryCreator)
        AppActions.unregister(.featurePushMyStories)
        AppActions.unregister(.featurePushArchivedStories)
        super.tearDown()
    }

    func testFeatureNavigationAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(PremiumLimitKind, AnalyticsContext?), Void>.featureShowPremiumLimit.name, "feature.showPremiumLimit")
        XCTAssertEqual(AppAction<(InactiveChannelsReason, AnalyticsContext?), Void>.featureShowInactiveChannels.name, "feature.showInactiveChannels")
        XCTAssertEqual(AppAction<(ReportContentSubject, String), Void>.featureReportContent.name, "feature.reportContent")
        XCTAssertEqual(AppAction<(() -> PlatformWindow?, Data, () -> Void), Signal<Never, NoError>>.featureReportAd.name, "feature.reportAd")
        XCTAssertEqual(AppAction<Void, Void>.featureBringMiniAppsToFront.name, "feature.bringMiniAppsToFront")
        XCTAssertEqual(AppAction<EnginePeer, Void>.featureOpenMainMiniApp.name, "feature.openMainMiniApp")
        XCTAssertEqual(AppAction<Void, Signal<Bool, NoError>>.featureHasOpenMiniApps.name, "feature.hasOpenMiniApps")
        XCTAssertEqual(AppAction<EnginePeer.Id, Signal<Bool, NoError>>.featureConfirmLockdownChatExtendedSignal.name, "feature.confirmLockdownChatExtendedSignal")
        XCTAssertEqual(AppAction<EnginePeer, ContextMenuItem?>.featureMakeGroupCallAvatarMenuItem.name, "feature.makeGroupCallAvatarMenuItem")
        XCTAssertEqual(AppAction<Int64, Bool>.featureFileSizeLimitExceed.name, "feature.fileSizeLimitExceed")
        XCTAssertEqual(AppAction<Int64?, Void>.featureShowFileLimit.name, "feature.showFileLimit")
        XCTAssertEqual(AppAction<EnginePeer.Id, Void>.featureShowCommunityView.name, "feature.showCommunityView")
        XCTAssertEqual(AppAction<(EnginePeer.Id, Bool), Signal<CommunityViewSnapshot, NoError>>.featureCommunityViewSnapshot.name, "feature.communityViewSnapshot")
        XCTAssertEqual(AppAction<([EnginePeer.Id], (() -> PlatformHost?)?), Void>.featureShowMultigift.name, "feature.showMultigift")
        XCTAssertEqual(AppAction<StoryPreloadInfo, Signal<Never, NoError>>.featurePreloadStoryMedia.name, "feature.preloadStoryMedia")
        XCTAssertEqual(AppAction<(PlatformWindow, PlatformHost?, EnginePeer.Id?), Void>.featureShowStoryCreator.name, "feature.showStoryCreator")
        XCTAssertEqual(AppAction<Void, Void>.featurePushMyStories.name, "feature.pushMyStories")
        XCTAssertEqual(AppAction<Void, Void>.featurePushArchivedStories.name, "feature.pushArchivedStories")
        AppActions.register(.featureShowPremiumLimit) { _, _ in }
        AppActions.register(.featureShowInactiveChannels) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.featureShowPremiumLimit))
        XCTAssertTrue(AppActions.isRegistered(.featureShowInactiveChannels))
    }
}

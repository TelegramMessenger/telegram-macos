import Cocoa
import XCTest
import AppAnalytics
import Postbox
import SwiftSignalKit
import LoomAppKit; import Colors
import TelegramContext
import TelegramCore
import TelegramTheme
import FeatureNavigation
import InputDataUI

final class FeatureNavigationAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.featureShowPremiumBoarding)
        AppActions.unregister(.featureShowProfilePremiumBoarding)
        AppActions.unregister(.featureShowSavedTagsPremiumBoarding)
        AppActions.unregister(.featureShowPremiumLimit)
        AppActions.unregister(.featureShowStarsPurchase)
        AppActions.unregister(.featureShowStarsPurchaseForStoryReply)
        AppActions.unregister(.featureSelectDate)
        AppActions.unregister(.featureShowInactiveChannels)
        AppActions.unregister(.featureReportContent)
        AppActions.unregister(.featureShowSponsoredReport)
        AppActions.unregister(.featureOpenStoryStats)
        AppActions.unregister(.featureShowBoostInfo)
        AppActions.unregister(.featureMakeCalendarController)
        AppActions.unregister(.featureOpenInstantView)
        AppActions.unregister(.featureBringMiniAppsToFront)
        AppActions.unregister(.featureOpenMainMiniApp)
        AppActions.unregister(.featureHasOpenMiniApps)
        AppActions.unregister(.featureConfirmLockdownChatExtendedSignal)
        AppActions.unregister(.featureMakeGroupCallAvatarMenuItem)
        AppActions.unregister(.featureFileSizeLimitExceed)
        AppActions.unregister(.featureShowFileLimit)
        AppActions.unregister(.featureUpdateAccountBirthday)
        AppActions.unregister(.communitySelectChatToAdd)
        AppActions.unregister(.featureShowCommunityView)
        AppActions.unregister(.featureCommunityViewSnapshot)
        AppActions.unregister(.featureShowMultigift)
        AppActions.unregister(.featureShowStarsProlongSubscriptionTopup)
        AppActions.unregister(.featureShowPremiumBoardingPrompt)
        AppActions.unregister(.featurePreloadStoryMedia)
        AppActions.unregister(.featureShowStoryCreator)
        AppActions.unregister(.featurePushMyStories)
        AppActions.unregister(.featurePushArchivedStories)
        super.tearDown()
    }

    func testFeatureNavigationAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(Window, PremiumBoardingSource?, Bool, TelegramPresentationTheme?, AnalyticsContext?), Void>.featureShowPremiumBoarding.name, "feature.showPremiumBoarding")
        XCTAssertEqual(AppAction<PeerId, Void>.featureShowProfilePremiumBoarding.name, "feature.showProfilePremiumBoarding")
        XCTAssertEqual(AppAction<(AnalyticsContext, (() -> NSView?)?), Void>.featureShowSavedTagsPremiumBoarding.name, "feature.showSavedTagsPremiumBoarding")
        XCTAssertEqual(AppAction<(PremiumLimitKind, AnalyticsContext?), Void>.featureShowPremiumLimit.name, "feature.showPremiumLimit")
        XCTAssertEqual(AppAction<(Window, CurrencyAmount.Currency, String?, Int64?, AnalyticsContext?), Void>.featureShowStarsPurchase.name, "feature.showStarsPurchase")
        XCTAssertEqual(AppAction<(Window, Int64, AnalyticsContext, (Bool) -> Void), Void>.featureShowStarsPurchaseForStoryReply.name, "feature.showStarsPurchaseForStoryReply")
        XCTAssertEqual(AppAction<(Window, Date?, Int32?, DateSelectorRequest, AnalyticsContext?, (Date, Int32?) -> Void, (() -> Void)?, (() -> Void)?), Void>.featureSelectDate.name, "feature.selectDate")
        XCTAssertEqual(AppAction<(InactiveChannelsReason, AnalyticsContext?), Void>.featureShowInactiveChannels.name, "feature.showInactiveChannels")
        XCTAssertEqual(AppAction<(ReportContentSubject, String), Void>.featureReportContent.name, "feature.reportContent")
        XCTAssertEqual(AppAction<(Window, String, String?, String, SponsoredReportPage, (SponsoredReportOption) -> Signal<SponsoredReportPage?, NoError>), Void>.featureShowSponsoredReport.name, "feature.showSponsoredReport")
        XCTAssertEqual(AppAction<(EngineStoryItem, EnginePeer, AnalyticsContext?), Void>.featureOpenStoryStats.name, "feature.openStoryStats")
        XCTAssertEqual(AppAction<(Window, Peer, ChannelBoostStatus, MyBoostStatus?, BoostInfoSource, TelegramPresentationTheme?), Void>.featureShowBoostInfo.name, "feature.showBoostInfo")
        XCTAssertEqual(AppAction<(Date, Int, Bool, CGFloat?, (Date) -> Void), LoomPresentable?>.featureMakeCalendarController.name, "feature.makeCalendarController")
        XCTAssertEqual(AppAction<(String, TelegramMediaWebpage), Void>.featureOpenInstantView.name, "feature.openInstantView")
        XCTAssertEqual(AppAction<Void, Void>.featureBringMiniAppsToFront.name, "feature.bringMiniAppsToFront")
        XCTAssertEqual(AppAction<EnginePeer, Void>.featureOpenMainMiniApp.name, "feature.openMainMiniApp")
        XCTAssertEqual(AppAction<Void, Signal<Bool, NoError>>.featureHasOpenMiniApps.name, "feature.hasOpenMiniApps")
        XCTAssertEqual(AppAction<PeerId, Signal<Bool, NoError>>.featureConfirmLockdownChatExtendedSignal.name, "feature.confirmLockdownChatExtendedSignal")
        XCTAssertEqual(AppAction<Peer, ContextMenuItem?>.featureMakeGroupCallAvatarMenuItem.name, "feature.makeGroupCallAvatarMenuItem")
        XCTAssertEqual(AppAction<Int64, Bool>.featureFileSizeLimitExceed.name, "feature.fileSizeLimitExceed")
        XCTAssertEqual(AppAction<Int64?, Void>.featureShowFileLimit.name, "feature.showFileLimit")
        XCTAssertEqual(AppAction<Date, Void>.featureUpdateAccountBirthday.name, "feature.updateAccountBirthday")
        XCTAssertEqual(AppAction<(String, [PeerId]), Signal<[PeerId], NoError>>.communitySelectChatToAdd.name, "community.selectChatToAdd")
        XCTAssertEqual(AppAction<PeerId, Void>.featureShowCommunityView.name, "feature.showCommunityView")
        XCTAssertEqual(AppAction<(PeerId, Bool), Signal<CommunityViewSnapshot, NoError>>.featureCommunityViewSnapshot.name, "feature.communityViewSnapshot")
        XCTAssertEqual(AppAction<([PeerId], (() -> NSView?)?), Void>.featureShowMultigift.name, "feature.showMultigift")
        XCTAssertEqual(AppAction<(Window, EnginePeer, Int64), Void>.featureShowStarsProlongSubscriptionTopup.name, "feature.showStarsProlongSubscriptionTopup")
        XCTAssertEqual(AppAction<(Window, FeaturePremiumBoardingPrompt, Bool, AnalyticsContext?, (() -> NSView?)?), Void>.featureShowPremiumBoardingPrompt.name, "feature.showPremiumBoardingPrompt")
        XCTAssertEqual(AppAction<StoryPreloadInfo, Signal<Never, NoError>>.featurePreloadStoryMedia.name, "feature.preloadStoryMedia")
        XCTAssertEqual(AppAction<(Window, NSView?), Void>.featureShowStoryCreator.name, "feature.showStoryCreator")
        XCTAssertEqual(AppAction<Void, Void>.featurePushMyStories.name, "feature.pushMyStories")
        XCTAssertEqual(AppAction<Void, Void>.featurePushArchivedStories.name, "feature.pushArchivedStories")
        AppActions.register(.featureShowPremiumBoarding) { _, _ in }
        AppActions.register(.featureShowPremiumLimit) { _, _ in }
        AppActions.register(.featureShowInactiveChannels) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.featureShowPremiumBoarding))
        XCTAssertTrue(AppActions.isRegistered(.featureShowPremiumLimit))
        XCTAssertTrue(AppActions.isRegistered(.featureShowInactiveChannels))
    }
}

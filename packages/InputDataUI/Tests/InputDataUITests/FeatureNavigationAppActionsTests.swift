import Cocoa
import XCTest
import AppAnalytics
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
@testable import InputDataUI

final class FeatureNavigationAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.featureShowPremiumBoarding)
        AppActions.unregister(.featureShowProfilePremiumBoarding)
        AppActions.unregister(.featureShowSavedTagsPremiumBoarding)
        AppActions.unregister(.featureShowPremiumLimit)
        AppActions.unregister(.featureShowStarsPurchase)
        AppActions.unregister(.featureShowStarsPurchaseForStoryReply)
        AppActions.unregister(.featureSelectDate)
        AppActions.unregister(.featureSelectTimeRange)
        AppActions.unregister(.featureShowInactiveChannels)
        AppActions.unregister(.featureReportContent)
        AppActions.unregister(.featureShowSponsoredReport)
        AppActions.unregister(.featureOpenStoryStats)
        AppActions.unregister(.featureShowBoostInfo)
        AppActions.unregister(.featureMakeCalendarController)
        AppActions.unregister(.featureMakePaymentsCheckoutController)
        AppActions.unregister(.featureOpenInstantView)
        AppActions.unregister(.featureMakeLocationPreviewController)
        AppActions.unregister(.featureShowFullExportModal)
        AppActions.unregister(.featureOpenJoinChatBotWebView)
        AppActions.unregister(.featureMakeGroupCallAvatarMenuItem)
        AppActions.unregister(.featureCreateSupergroup)
        AppActions.unregister(.featureShareLink)
        AppActions.unregister(.featureFileSizeLimitExceed)
        AppActions.unregister(.featureShowFileLimit)
        AppActions.unregister(.featureUpdateAccountBirthday)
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
        XCTAssertEqual(AppAction<(Window, TimePickerOption, TimePickerOption, String, String, String, String, (TimePickerOption, TimePickerOption) -> Void), Void>.featureSelectTimeRange.name, "feature.selectTimeRange")
        XCTAssertEqual(AppAction<(InactiveChannelsReason, AnalyticsContext?), Void>.featureShowInactiveChannels.name, "feature.showInactiveChannels")
        XCTAssertEqual(AppAction<(ReportContentSubject, String), Void>.featureReportContent.name, "feature.reportContent")
        XCTAssertEqual(AppAction<(Window, String, String?, String, SponsoredReportPage, (SponsoredReportOption) -> Signal<SponsoredReportPage?, NoError>), Void>.featureShowSponsoredReport.name, "feature.showSponsoredReport")
        XCTAssertEqual(AppAction<(EngineStoryItem, EnginePeer, AnalyticsContext?), Void>.featureOpenStoryStats.name, "feature.openStoryStats")
        XCTAssertEqual(AppAction<(Window, Peer, ChannelBoostStatus, MyBoostStatus?, BoostInfoSource, TelegramPresentationTheme?), Void>.featureShowBoostInfo.name, "feature.showBoostInfo")
        XCTAssertEqual(AppAction<(Date, Int, Bool, CGFloat?, (Date) -> Void), ViewController?>.featureMakeCalendarController.name, "feature.makeCalendarController")
        XCTAssertEqual(AppAction<(BotPaymentInvoiceSource, TelegramMediaInvoice, AnalyticsContext?, ((PaymentCheckoutResult) -> Void)?), ModalViewController?>.featureMakePaymentsCheckoutController.name, "feature.makePaymentsCheckoutController")
        XCTAssertEqual(AppAction<(String, TelegramMediaWebpage), Void>.featureOpenInstantView.name, "feature.openInstantView")
        XCTAssertEqual(AppAction<String, Signal<ModalViewController?, NoError>>.featureMakeLocationPreviewController.name, "feature.makeLocationPreviewController")
        XCTAssertEqual(AppAction<Void, Void>.featureShowFullExportModal.name, "feature.showFullExportModal")
        XCTAssertEqual(AppAction<(PeerId, String?, Int64, PeerId?, AnalyticsContext?), Void>.featureOpenJoinChatBotWebView.name, "feature.openJoinChatBotWebView")
        XCTAssertEqual(AppAction<Peer, ContextMenuItem?>.featureMakeGroupCallAvatarMenuItem.name, "feature.makeGroupCallAvatarMenuItem")
        XCTAssertEqual(AppAction<String, Signal<PeerId?, NoError>>.featureCreateSupergroup.name, "feature.createSupergroup")
        XCTAssertEqual(AppAction<(Window, String), Void>.featureShareLink.name, "feature.shareLink")
        XCTAssertEqual(AppAction<Int64, Bool>.featureFileSizeLimitExceed.name, "feature.fileSizeLimitExceed")
        XCTAssertEqual(AppAction<Int64?, Void>.featureShowFileLimit.name, "feature.showFileLimit")
        XCTAssertEqual(AppAction<Date, Void>.featureUpdateAccountBirthday.name, "feature.updateAccountBirthday")
        AppActions.register(.featureShowPremiumBoarding) { _, _ in }
        AppActions.register(.featureShowPremiumLimit) { _, _ in }
        AppActions.register(.featureShowInactiveChannels) { _, _ in }
        AppActions.register(.featureOpenJoinChatBotWebView) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.featureShowPremiumBoarding))
        XCTAssertTrue(AppActions.isRegistered(.featureShowPremiumLimit))
        XCTAssertTrue(AppActions.isRegistered(.featureShowInactiveChannels))
        XCTAssertTrue(AppActions.isRegistered(.featureOpenJoinChatBotWebView))
    }
}

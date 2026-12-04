import XCTest
import AppAnalytics
import ChatModeTypes
import ColorPalette
import InAppSettings
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils
@testable import SettingsUI

final class SettingsAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.settingsShowApplyAutoremoveToExisting)
        AppActions.unregister(.settingsWithWalletAvailability)
        AppActions.unregister(.settingsHasWallet)
        AppActions.unregister(.settingsShowWallet)
        AppActions.unregister(.settingsWalletBalance)
        AppActions.unregister(.settingsDictatorStatus)
        AppActions.unregister(.settingsDictatorOpen)
        AppActions.unregister(.settingsShowMultigift)
        AppActions.unregister(.settingsOpenQrStudio)
        AppActions.unregister(.settingsPrefetchQrStudio)
        AppActions.unregister(.settingsShowFeatureIntro)
        AppActions.unregister(.settingsShowStarsList)
        AppActions.unregister(.settingsMakePassportController)
        AppActions.unregister(.settingsMakeBusinessChatbotController)
        AppActions.unregister(.settingsMakePremiumBoardingController)
        AppActions.unregister(.settingsShowPremiumBoarding)
        AppActions.unregister(.settingsShowPhotosGallery)
        AppActions.unregister(.settingsOpenWebBot)
        AppActions.unregister(.settingsOpenInstantView)
        AppActions.unregister(.settingsCachedInstantPage)
        AppActions.unregister(.settingsUpdateCachedInstantPage)
        AppActions.unregister(.settingsShareLink)
        AppActions.unregister(.settingsUpdateBirthday)
        AppActions.unregister(.settingsOpenPeerInfo)
        AppActions.unregister(.settingsSelectPrivacyPeers)
        AppActions.unregister(.settingsMakeSelectColorController)
        AppActions.unregister(.settingsDownloadAndApplyCloudTheme)
        AppActions.unregister(.settingsInAppLink)
        AppActions.unregister(.settingsCloudThemes)
        AppActions.unregister(.settingsApplyMessageEntities)
        AppActions.unregister(.settingsFormatPhoneNumber)
        AppActions.unregister(.settingsUpdatePrivacy)
        AppActions.unregister(.settingsMakeChatController)
        AppActions.unregister(.settingsPushPeerInfo)
        AppActions.unregister(.settingsOpenAccount)
        AppActions.unregister(.settingsAccountUnreadCount)
        AppActions.unregister(.settingsMakeChatListFiltersListController)
        AppActions.unregister(.settingsOpenFaq)
        AppActions.unregister(.settingsShowStories)
        AppActions.unregister(.settingsMakeBirthdayCalendarController)
        AppActions.unregister(.settingsShowPremiumLimit)
        super.tearDown()
    }

    func testSavedBirthdayDatesPreserveTheSelectedDayAndOptionalYear() throws {
        let calendar = Calendar(identifier: .gregorian)
        for (day, month, year): (Int, Int, Int32?) in [(12, 5, 1994), (29, 2, 2000), (29, 2, nil)] {
            let birthday = TelegramBirthday(day: Int32(day), month: Int32(month), year: year)
            let date = try XCTUnwrap(birthday.dateForPicker)
            let components = calendar.dateComponents([.year, .month, .day], from: date)
            XCTAssertEqual(components.day, day)
            XCTAssertEqual(components.month, month)
            if let year {
                XCTAssertEqual(components.year, Int(year))
            }
            XCTAssertEqual(date.birthday, birthday)
        }
        XCTAssertNil(TelegramBirthday(day: 31, month: 2, year: 2000).dateForPicker)
    }

    func testSettingsAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(Int32, ([PeerId]) -> Signal<Never, NoError>), Void>.settingsShowApplyAutoremoveToExisting.name, "settings.showApplyAutoremoveToExisting")
        XCTAssertEqual(AppAction<((Bool) -> Void), Void>.settingsWithWalletAvailability.name, "settings.withWalletAvailability")
        XCTAssertEqual(AppAction<Void, Bool>.settingsHasWallet.name, "settings.hasWallet")
        XCTAssertEqual(AppAction<(Window, (() -> NSView?)?), Void>.settingsShowWallet.name, "settings.showWallet")
        XCTAssertEqual(AppAction<Void, Signal<Int64?, NoError>>.settingsWalletBalance.name, "settings.walletBalance")
        XCTAssertEqual(AppAction<Void, Signal<String?, NoError>>.settingsDictatorStatus.name, "settings.dictatorStatus")
        XCTAssertEqual(AppAction<Void, Void>.settingsDictatorOpen.name, "settings.dictatorOpen")
        XCTAssertEqual(AppAction<(() -> NSView?)?, Void>.settingsShowMultigift.name, "settings.showMultigift")
        XCTAssertEqual(AppAction<((() -> NSView?)?, AnalyticsContext), Void>.settingsOpenQrStudio.name, "settings.openQrStudio")
        XCTAssertEqual(AppAction<Void, Void>.settingsPrefetchQrStudio.name, "settings.prefetchQrStudio")
        XCTAssertEqual(AppAction<SettingsFeatureIntro, Void>.settingsShowFeatureIntro.name, "settings.showFeatureIntro")
        XCTAssertEqual(AppAction<(SettingsStarsCurrency, (() -> NSView?)?), Void>.settingsShowStarsList.name, "settings.showStarsList")
        XCTAssertEqual(AppAction<Peer, ViewController?>.settingsMakePassportController.name, "settings.makePassportController")
        XCTAssertEqual(AppAction<Void, ViewController?>.settingsMakeBusinessChatbotController.name, "settings.makeBusinessChatbotController")
        XCTAssertEqual(AppAction<SettingsPremiumSource, ViewController?>.settingsMakePremiumBoardingController.name, "settings.makePremiumBoardingController")
        XCTAssertEqual(AppAction<(SettingsPremiumSource, Bool, Window, (() -> NSView?)?), Void>.settingsShowPremiumBoarding.name, "settings.showPremiumBoarding")
        XCTAssertEqual(AppAction<(PeerId, AnyHashable, InteractionContentViewProtocol?), Void>.settingsShowPhotosGallery.name, "settings.showPhotosGallery")
        XCTAssertEqual(AppAction<(AttachMenuBot, AnalyticsContext), Void>.settingsOpenWebBot.name, "settings.openWebBot")
        XCTAssertEqual(AppAction<(String, TelegramMediaWebpage, String?), Void>.settingsOpenInstantView.name, "settings.openInstantView")
        XCTAssertEqual(AppAction<String, Signal<SettingsCachedInstantPage?, NoError>>.settingsCachedInstantPage.name, "settings.cachedInstantPage")
        XCTAssertEqual(AppAction<(String, TelegramMediaWebpage?), Signal<Void, NoError>>.settingsUpdateCachedInstantPage.name, "settings.updateCachedInstantPage")
        XCTAssertEqual(AppAction<String, Void>.settingsShareLink.name, "settings.shareLink")
        XCTAssertEqual(AppAction<Date, Void>.settingsUpdateBirthday.name, "settings.updateBirthday")
        XCTAssertEqual(AppAction<(NavigationViewController, PeerId), Void>.settingsOpenPeerInfo.name, "settings.openPeerInfo")
        XCTAssertEqual(AppAction<(Window, String, Bool, Bool, Set<PeerId>), Signal<[PeerId], NoError>>.settingsSelectPrivacyPeers.name, "settings.selectPrivacyPeers")
        XCTAssertEqual(AppAction<Peer, ViewController?>.settingsMakeSelectColorController.name, "settings.makeSelectColorController")
        XCTAssertEqual(AppAction<(TelegramTheme, ColorPalette?, Bool), Signal<Never, Void>>.settingsDownloadAndApplyCloudTheme.name, "settings.downloadAndApplyCloudTheme")
        XCTAssertEqual(AppAction<NSString, AppearanceInAppLink>.settingsInAppLink.name, "settings.inAppLink")
        XCTAssertEqual(AppAction<Void, Signal<CloudThemesCachedData, NoError>>.settingsCloudThemes.name, "settings.cloudThemes")
        XCTAssertEqual(AppAction<([MessageAttribute], String, CGFloat, Bool, Bool), NSAttributedString>.settingsApplyMessageEntities.name, "settings.applyMessageEntities")
        XCTAssertEqual(AppAction<String, String>.settingsFormatPhoneNumber.name, "settings.formatPhoneNumber")
        XCTAssertEqual(AppAction<(SelectivePrivacySettings, SelectivePrivacySettingsKind), Void>.settingsUpdatePrivacy.name, "settings.updatePrivacy")
        XCTAssertEqual(AppAction<ChatLocation, ViewController>.settingsMakeChatController.name, "settings.makeChatController")
        XCTAssertEqual(AppAction<(NavigationViewController, PeerId, Bool), Void>.settingsPushPeerInfo.name, "settings.pushPeerInfo")
        XCTAssertEqual(AppAction<AccountRecordId, Void>.settingsOpenAccount.name, "settings.openAccount")
        XCTAssertEqual(AppAction<Account, Signal<Int32, NoError>>.settingsAccountUnreadCount.name, "settings.accountUnreadCount")
        XCTAssertEqual(AppAction<Void, ViewController>.settingsMakeChatListFiltersListController.name, "settings.makeChatListFiltersListController")
        XCTAssertEqual(AppAction<Void, Void>.settingsOpenFaq.name, "settings.openFaq")
        XCTAssertEqual(AppAction<(Bool, StoryInitialIndex?, Bool, AnalyticsContext), Void>.settingsShowStories.name, "settings.showStories")
        XCTAssertEqual(AppAction<(Date, (Date) -> Void), ModalViewController?>.settingsMakeBirthdayCalendarController.name, "settings.makeBirthdayCalendarController")
        XCTAssertEqual(AppAction<SettingsPremiumLimit, Void>.settingsShowPremiumLimit.name, "settings.showPremiumLimit")
        AppActions.register(.settingsShowApplyAutoremoveToExisting) { _, _ in }
        AppActions.register(.settingsHasWallet) { _, _ in false }
        AppActions.register(.settingsDictatorOpen) { _, _ in }
        AppActions.register(.settingsShowFeatureIntro) { _, _ in }
        AppActions.register(.settingsMakeBirthdayCalendarController) { _, _ in nil }
        AppActions.register(.settingsShowPremiumLimit) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.settingsShowApplyAutoremoveToExisting))
        XCTAssertTrue(AppActions.isRegistered(.settingsHasWallet))
        XCTAssertTrue(AppActions.isRegistered(.settingsDictatorOpen))
        XCTAssertTrue(AppActions.isRegistered(.settingsShowFeatureIntro))
        XCTAssertTrue(AppActions.isRegistered(.settingsMakeBirthdayCalendarController))
        XCTAssertTrue(AppActions.isRegistered(.settingsShowPremiumLimit))
    }
}

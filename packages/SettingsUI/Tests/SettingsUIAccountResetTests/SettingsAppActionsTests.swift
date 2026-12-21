import LoomCore
import XCTest
import AppAnalytics
import ChatModeTypes
import ColorPalette
import InAppSettings
import Postbox
import SwiftSignalKit
import LoomAppKit; import Colors
import TelegramContext
import TelegramCore
import TelegramUtils
@testable import SettingsUI
import InputDataUI

final class SettingsAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.settingsWithWalletAvailability)
        AppActions.unregister(.settingsHasWallet)
        AppActions.unregister(.settingsShowWallet)
        AppActions.unregister(.settingsWalletBalance)
        AppActions.unregister(.settingsDictatorStatus)
        AppActions.unregister(.settingsDictatorOpen)
        AppActions.unregister(.settingsOpenQrStudio)
        AppActions.unregister(.settingsPrefetchQrStudio)
        AppActions.unregister(.settingsShowStarsList)
        AppActions.unregister(.settingsMakePremiumBoardingController)
        AppActions.unregister(.settingsShowPremiumBoarding)
        AppActions.unregister(.settingsShowPhotosGallery)
        AppActions.unregister(.settingsOpenWebBot)
        AppActions.unregister(.settingsOpenInstantView)
        AppActions.unregister(.settingsCachedInstantPage)
        AppActions.unregister(.settingsUpdateCachedInstantPage)
        AppActions.unregister(.settingsSelectPrivacyPeers)
        AppActions.unregister(.settingsDownloadAndApplyCloudTheme)
        AppActions.unregister(.settingsInAppLink)
        AppActions.unregister(.settingsCloudThemes)
        AppActions.unregister(.settingsUpdatePrivacy)
        AppActions.unregister(.settingsMakeChatController)
        AppActions.unregister(.settingsPushPeerInfo)
        AppActions.unregister(.settingsOpenAccount)
        AppActions.unregister(.settingsAccountUnreadCount)
        AppActions.unregister(.settingsShowStories)
        super.tearDown()
    }

    func testSettingsAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<((Bool) -> Void), Void>.settingsWithWalletAvailability.name, "settings.withWalletAvailability")
        XCTAssertEqual(AppAction<Void, Bool>.settingsHasWallet.name, "settings.hasWallet")
        XCTAssertEqual(AppAction<(Window, (() -> NSView?)?), Void>.settingsShowWallet.name, "settings.showWallet")
        XCTAssertEqual(AppAction<Void, Signal<Int64?, NoError>>.settingsWalletBalance.name, "settings.walletBalance")
        XCTAssertEqual(AppAction<Void, Signal<Value?, NoError>>.settingsDictatorStatus.name, "settings.dictatorStatus")
        XCTAssertEqual(AppAction<Void, Void>.settingsDictatorOpen.name, "settings.dictatorOpen")
        XCTAssertEqual(AppAction<((() -> NSView?)?, AnalyticsContext), Void>.settingsOpenQrStudio.name, "settings.openQrStudio")
        XCTAssertEqual(AppAction<Void, Void>.settingsPrefetchQrStudio.name, "settings.prefetchQrStudio")
        XCTAssertEqual(AppAction<(SettingsStarsCurrency, (() -> NSView?)?), Void>.settingsShowStarsList.name, "settings.showStarsList")
        XCTAssertEqual(AppAction<SettingsPremiumSource, LoomScreenHost?>.settingsMakePremiumBoardingController.name, "settings.makePremiumBoardingController")
        XCTAssertEqual(AppAction<(SettingsPremiumSource, Bool, Window, (() -> NSView?)?), Void>.settingsShowPremiumBoarding.name, "settings.showPremiumBoarding")
        XCTAssertEqual(AppAction<(PeerId, AnyHashable, InteractionContentViewProtocol?), Void>.settingsShowPhotosGallery.name, "settings.showPhotosGallery")
        XCTAssertEqual(AppAction<(AttachMenuBot, AnalyticsContext), Void>.settingsOpenWebBot.name, "settings.openWebBot")
        XCTAssertEqual(AppAction<(String, TelegramMediaWebpage, String?), Void>.settingsOpenInstantView.name, "settings.openInstantView")
        XCTAssertEqual(AppAction<String, Signal<SettingsCachedInstantPage?, NoError>>.settingsCachedInstantPage.name, "settings.cachedInstantPage")
        XCTAssertEqual(AppAction<(String, TelegramMediaWebpage?), Signal<Void, NoError>>.settingsUpdateCachedInstantPage.name, "settings.updateCachedInstantPage")
        XCTAssertEqual(AppAction<(Window, String, Bool, Bool, Set<PeerId>), Signal<[PeerId], NoError>>.settingsSelectPrivacyPeers.name, "settings.selectPrivacyPeers")
        XCTAssertEqual(AppAction<(TelegramTheme, ColorPalette?, Bool), Signal<Never, Void>>.settingsDownloadAndApplyCloudTheme.name, "settings.downloadAndApplyCloudTheme")
        XCTAssertEqual(AppAction<NSString, AppearanceInAppLink>.settingsInAppLink.name, "settings.inAppLink")
        XCTAssertEqual(AppAction<Void, Signal<CloudThemesCachedData, NoError>>.settingsCloudThemes.name, "settings.cloudThemes")
        XCTAssertEqual(AppAction<(SelectivePrivacySettings, SelectivePrivacySettingsKind), Void>.settingsUpdatePrivacy.name, "settings.updatePrivacy")
        XCTAssertEqual(AppAction<ChatLocation, LoomScreenHost>.settingsMakeChatController.name, "settings.makeChatController")
        XCTAssertEqual(AppAction<(LoomNavigationHost, PeerId, Bool), Void>.settingsPushPeerInfo.name, "settings.pushPeerInfo")
        XCTAssertEqual(AppAction<AccountRecordId, Void>.settingsOpenAccount.name, "settings.openAccount")
        XCTAssertEqual(AppAction<Account, Signal<Int32, NoError>>.settingsAccountUnreadCount.name, "settings.accountUnreadCount")
        XCTAssertEqual(AppAction<(Bool, StoryInitialIndex?, Bool, AnalyticsContext), Void>.settingsShowStories.name, "settings.showStories")
        AppActions.register(.settingsHasWallet) { _, _ in false }
        AppActions.register(.settingsDictatorOpen) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.settingsHasWallet))
        XCTAssertTrue(AppActions.isRegistered(.settingsDictatorOpen))
    }
}

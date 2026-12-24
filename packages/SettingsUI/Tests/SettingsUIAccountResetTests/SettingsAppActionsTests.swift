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
    func testSettingsAppActionsRegisterByTypedKey() {
        XCTAssertEqual((.settingsWithWalletAvailability as AppAction<((Bool) -> Void), Void>).name, "settings.withWalletAvailability")
        XCTAssertEqual((.settingsHasWallet as AppAction<Void, Bool>).name, "settings.hasWallet")
        XCTAssertEqual((.settingsShowWallet as AppAction<(PlatformWindow, (() -> LoomHost?)?), Void>).name, "settings.showWallet")
        XCTAssertEqual((.settingsWalletBalance as AppAction<Void, Signal<Int64?, NoError>>).name, "settings.walletBalance")
        XCTAssertEqual((.settingsDictatorStatus as AppAction<Void, Signal<Value?, NoError>>).name, "settings.dictatorStatus")
        XCTAssertEqual((.settingsDictatorOpen as AppAction<Void, Void>).name, "settings.dictatorOpen")
        XCTAssertEqual((.settingsOpenQrStudio as AppAction<((() -> LoomHost?)?, AnalyticsContext), Void>).name, "settings.openQrStudio")
        XCTAssertEqual((.settingsPrefetchQrStudio as AppAction<Void, Void>).name, "settings.prefetchQrStudio")
        XCTAssertEqual((.settingsShowStarsList as AppAction<(SettingsStarsCurrency, (() -> LoomHost?)?), Void>).name, "settings.showStarsList")
        XCTAssertEqual((.settingsShowPremiumBoarding as AppAction<(SettingsPremiumSource, Bool, PlatformWindow, (() -> LoomHost?)?), Void>).name, "settings.showPremiumBoarding")
        XCTAssertEqual((.settingsShowPhotosGallery as AppAction<(PeerId, AnyHashable, InteractionContentViewProtocol?), Void>).name, "settings.showPhotosGallery")
        XCTAssertEqual((.settingsOpenWebBot as AppAction<(AttachMenuBot, AnalyticsContext), Void>).name, "settings.openWebBot")
        XCTAssertEqual((.settingsOpenInstantView as AppAction<(String, TelegramMediaWebpage, String?), Void>).name, "settings.openInstantView")
        XCTAssertEqual((.settingsCachedInstantPage as AppAction<String, Signal<SettingsCachedInstantPage?, NoError>>).name, "settings.cachedInstantPage")
        XCTAssertEqual((.settingsUpdateCachedInstantPage as AppAction<(String, TelegramMediaWebpage?), Signal<Void, NoError>>).name, "settings.updateCachedInstantPage")
        XCTAssertEqual((.settingsSelectPrivacyPeers as AppAction<(PlatformWindow, String, Bool, Bool, Set<PeerId>), Signal<[PeerId], NoError>>).name, "settings.selectPrivacyPeers")
        XCTAssertEqual((.settingsDownloadAndApplyCloudTheme as AppAction<(TelegramTheme, ColorPalette?, Bool), Signal<Never, Void>>).name, "settings.downloadAndApplyCloudTheme")
        XCTAssertEqual((.settingsInAppLink as AppAction<NSString, AppearanceInAppLink>).name, "settings.inAppLink")
        XCTAssertEqual((.settingsCloudThemes as AppAction<Void, Signal<CloudThemesCachedData, NoError>>).name, "settings.cloudThemes")
        XCTAssertEqual((.settingsUpdatePrivacy as AppAction<(SelectivePrivacySettings, SelectivePrivacySettingsKind), Void>).name, "settings.updatePrivacy")
        XCTAssertEqual((.settingsPushPeerInfo as AppAction<(LoomNavigationHost, PeerId, Bool), Void>).name, "settings.pushPeerInfo")
        XCTAssertEqual((.settingsOpenAccount as AppAction<AccountRecordId, Void>).name, "settings.openAccount")
        XCTAssertEqual((.settingsAccountUnreadCount as AppAction<Account, Signal<Int32, NoError>>).name, "settings.accountUnreadCount")
        XCTAssertEqual((.settingsShowStories as AppAction<(Bool, StoryInitialIndex?, Bool, AnalyticsContext), Void>).name, "settings.showStories")
        defer {
            AppActions.unregister(.settingsHasWallet)
            AppActions.unregister(.settingsDictatorOpen)
        }
        AppActions.register(.settingsHasWallet) { _, _ in false }
        AppActions.register(.settingsDictatorOpen) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.settingsHasWallet))
        XCTAssertTrue(AppActions.isRegistered(.settingsDictatorOpen))
    }
}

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
        XCTAssertEqual((.settingsShowWallet as AppAction<(PlatformWindow, (() -> LoomHost?)?), Void>).name, "settings.showWallet")
        XCTAssertEqual((.settingsWalletBalance as AppAction<Void, Signal<Int64?, NoError>>).name, "settings.walletBalance")
        XCTAssertEqual((.settingsDictatorStatus as AppAction<Void, Signal<Value?, NoError>>).name, "settings.dictatorStatus")
        XCTAssertEqual((.settingsDictatorOpen as AppAction<Void, Void>).name, "settings.dictatorOpen")
        XCTAssertEqual((.settingsDownloadAndApplyCloudTheme as AppAction<(TelegramTheme, ColorPalette?, Bool), Signal<Never, Void>>).name, "settings.downloadAndApplyCloudTheme")
        XCTAssertEqual((.settingsCloudThemes as AppAction<Void, Signal<CloudThemesCachedData, NoError>>).name, "settings.cloudThemes")
        XCTAssertEqual((.settingsUpdatePrivacy as AppAction<(SelectivePrivacySettings, SelectivePrivacySettingsKind), Void>).name, "settings.updatePrivacy")
        XCTAssertEqual((.settingsOpenAccount as AppAction<AccountRecordId, Void>).name, "settings.openAccount")
        XCTAssertEqual((.settingsAccountUnreadCount as AppAction<Account, Signal<Int32, NoError>>).name, "settings.accountUnreadCount")
        defer {
            AppActions.unregister(.featureHasWallet)
            AppActions.unregister(.settingsDictatorOpen)
        }
        AppActions.register(.featureHasWallet) { _, _ in false }
        AppActions.register(.settingsDictatorOpen) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.featureHasWallet))
        XCTAssertTrue(AppActions.isRegistered(.settingsDictatorOpen))
    }
}

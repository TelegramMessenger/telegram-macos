import Foundation
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
#if !SHARE
import InAppSettings
#endif
#if canImport(BuildConfig)
import BuildConfig
#endif

public protocol SharedAccountContextProtocol: AnyObject {
    var accountManager: AccountManager<TelegramAccountManagerTypes> { get }
    #if canImport(BuildConfig)
    var appEncryptionValue: AppEncryptionParameters { get }
    #endif
    var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { get }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { get }

    #if !SHARE
    var baseSettings: BaseApplicationSettings { get }
    var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { get }
    func isLite(_ key: LiteModeKey) -> Bool
    func beginNewAuth(testingEnvironment: Bool)
    func switchToAccount(id: AccountRecordId, action: LaunchNavigation?)
    var hasActiveCall: Bool { get }
    #if os(macOS)
    var callStatusBarMenuItems: (() -> [ContextMenuItem])? { get set }
    #endif
    func endCurrentCall() -> Signal<Bool, NoError>
    func endGroupCall(terminate: Bool) -> Signal<Bool, NoError>
    func updateStatusBarImage(_ image: LoomPixelImage?, isTemplate: Bool)
    #endif
}

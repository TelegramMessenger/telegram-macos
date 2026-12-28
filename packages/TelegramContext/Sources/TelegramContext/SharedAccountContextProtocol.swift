import BuildConfig
import Foundation
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
#if !SHARE
import InAppSettings
import PlatformServices
#endif

#if !SHARE
public struct AppLockState: Equatable {
    public var isScreenLocked = false, isPasscodeLocked = false
    public var isLocked: Bool { isScreenLocked || isPasscodeLocked }
    public init() {}
}
#endif

public protocol SharedAccountContextProtocol: AnyObject {
    var accountManager: AccountManager<TelegramAccountManagerTypes> { get }
    var appEncryptionValue: AppEncryptionParameters { get }
    var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { get }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { get }

    #if !SHARE
    var lockState: AppLockState { get }
    var lockStates: Signal<AppLockState, NoError> { get }
    var baseSettings: BaseApplicationSettings { get }
    var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { get }
    func isLite(_ key: LiteModeKey) -> Bool
    func beginNewAuth(testingEnvironment: Bool)
    func openAccount(id: AccountRecordId)
    func switchToAccount(id: AccountRecordId, action: LaunchNavigation?)
    @discardableResult func inMainWindow(of context: any AccountContextProtocol, _ action: @escaping (any AccountContextProtocol) -> Void) -> Disposable
    var systemProxy: SystemProxyFollower? { get }
    var hasActiveCall: Bool { get }
    var callStatusBarMenuItems: (() -> [ContextMenuItem])? { get set }
    func endCurrentCall() -> Signal<Bool, NoError>
    func endGroupCall(terminate: Bool) -> Signal<Bool, NoError>
    func updateStatusBarImage(_ image: LoomPixelImage?, isTemplate: Bool)
    #endif
}

#if !SHARE
public extension SharedAccountContextProtocol {
    var lockState: AppLockState { AppLockState() }
    var lockStates: Signal<AppLockState, NoError> { .single(lockState) }
    var isPasscodeLocked: Signal<Bool, NoError> { lockStates |> map(\.isPasscodeLocked) |> distinctUntilChanged }
    func openAccount(id: AccountRecordId) { switchToAccount(id: id, action: nil) }
    var systemProxy: SystemProxyFollower? { nil }
    @discardableResult func inMainWindow(of context: any AccountContextProtocol, _ action: @escaping (any AccountContextProtocol) -> Void) -> Disposable {
        action(context)
        return EmptyDisposable
    }
}

public extension AccountContextProtocol {
    /// For what outlives a change of account (the music bar, the media viewer): a chat's own window stays; else the main window, back on this account.
    func whereShown(_ action: @escaping (any AccountContextProtocol) -> Void) {
        if isExternal { action(self) } else { sharedContext.inMainWindow(of: self, action) }
    }
}
#endif

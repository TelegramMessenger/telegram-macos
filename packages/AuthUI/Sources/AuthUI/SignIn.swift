import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomSignalBridge
import LoomTelegramAPI
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramTheme
import TelegramUtils

public final class SignIn {
    public let account: UnauthorizedAccount
    public let screen: LoomScreenController
    public let modal: LoomNavigationHost

    private let updates: Disposable
    private let requests: SignInRequests

    public init?(_ request: OpenAccounts.SignInRequest, accounts: OpenAccounts, window: LoomPlatformWindow & PlatformWindow, frame: CGRect, switchToAccount: @escaping (AccountRecordId) -> Void) {
        let host = AuthStepsHost(window: window), manager = accounts.manager
        let opened = accounts.states |> map { (primary: $0.primary, accounts: $0.accounts.map { ($0.0, $0.1) }) }
        let requests = SignInRequests(account: request.account, accountManager: manager, activeAccounts: opened, otherAccounts: request.otherAccounts, switchToAccount: switchToAccount, steps: host)
        guard let environment = InputDataUIHooks.loomEnvironment(theme), let screen = host.makeScreen(environment: environment, backend: requests) else { return nil }
        (account, self.screen, self.requests) = (request.account, screen, requests)
        updates = managedAppConfigurationUpdates(accountManager: manager, network: account.network).start()
        modal = LoomNavigationHost(type(of: screen), screen, window)
        modal._frameRect = frame
        modal.alwaysAnimate = true
        let options = modal.modalOptions
        options.fillsWindow = screen.meta["fullScreen"]?.isTruthy == true
        options.isClosable = screen.meta["closable"]?.isTruthy != false
        options.dynamicBackground = { [weak screen] in (screen?.backdorColor).map { PlatformColor($0) } ?? .clear }
        options.onEscape = { [weak screen] in screen?.handle("escape") == true ? .invoked : .rejected }
        account.shouldBeServiceTaskMaster.set(.single(.now))
    }

    deinit {
        account.shouldBeServiceTaskMaster.set(.single(.never))
        updates.dispose()
    }

    public static func data(for call: LoomCall) -> (any LoomAppDataBackend)? {
        (call.origin as? LoomView).flatMap { LoomScreenController.account(of: $0) as? SignInRequests ?? LoomScreenController.owner(of: $0)?.host() }
    }

    public func applyExternalLoginCode(_ code: String) { requests.applyExternalLoginCode(code) }
}

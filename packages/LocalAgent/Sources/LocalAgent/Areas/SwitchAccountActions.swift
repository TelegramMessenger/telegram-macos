import Localization
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

public protocol LocalAgentSwitchAccountEnvironment: AnyObject {
    func accountTitle() -> String?
    func bringAccountToFront() -> String?
}

public extension LocalAgentSwitchAccountEnvironment {
    func accountTitle() -> String? {
        return nil
    }

    func bringAccountToFront() -> String? {
        return "switching accounts is not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performSwitchAccount(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "switch_account" else {
            return nil
        }
        let title = environment.accountTitle() ?? L.switchAccount.actionsConversationAccount
        guard isBackground else {
            return .success(["account": title, "switched": false, "note": "This account is already the one open in Telegram."])
        }
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L.switchAccount.actionsSwitchAccountTitle, text: L.switchAccount.actionsSwitchAccount(title), actionTitle: L.switchAccount.actionsSwitch)).flatMap { () -> Result<Any, LocalAgentActionError> in
            self.environment.bringAccountToFront().map { .failure(.failed($0)) } ?? .success(["account": title, "switched": true, "note": "Telegram is switching; wait a few seconds before on-screen actions like open_chat."])
        }
    }
}

extension TelegramAgentEnvironment {
    func accountTitle() -> String? {
        let peerId = context.peerId
        guard let user = wait(context.account.postbox.transaction { $0.getPeer(peerId) as? TelegramUser }).flatMap({ $0 }) else {
            return nil
        }
        let name = [user.firstName, user.lastName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        return name.isEmpty ? user.addressName.map { "@" + $0 } : name
    }

    func bringAccountToFront() -> String? {
        guard AppActions.isRegistered(.localAgentSwitchAccount) else {
            return L.switchAccountActions.switchingAccountsIsNotSupportedHere
        }
        let context = self.context
        self.onMainAsync {
            AppActions.perform(.localAgentSwitchAccount, context)
        }
        return nil
    }
}

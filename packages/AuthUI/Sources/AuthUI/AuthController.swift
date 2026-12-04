import Cocoa
import TGUIKit
import TelegramCore
import TelegramContext
import TelegramTheme
import InputDataUI

public func AuthController(_ account: UnauthorizedAccount, sharedContext: any SharedAccountContextProtocol, otherAccountPhoneNumbers: ((String, AccountRecordId, Bool)?, [(String, AccountRecordId, Bool)])) -> (controller: ViewController, session: AuthSession)? {
    guard let environment = InputDataUIHooks.shared.loomEnvironment(theme) else { return nil }
    let session = AuthSession(account, sharedContext: sharedContext, otherAccountPhoneNumbers: otherAccountPhoneNumbers)
    guard let screen = LoomScreens.controller("auth.root", environment: environment, native: ["session": session]) else { return nil }
    return (screen, session)
}

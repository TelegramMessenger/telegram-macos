import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI

public func PasscodeLockController(_ accountManager: AccountManager<TelegramAccountManagerTypes>, useTouchId: Bool, logoutImpl: @escaping () -> Signal<Bool, NoError> = { .single(true) }, onUnlock: @escaping () -> Void) -> ModalViewController? {
    guard let environment = InputDataUIHooks.shared.loomEnvironment(theme) else { return nil }
    let lock = PasscodeLock(accountManager, useTouchId: useTouchId, logoutImpl: logoutImpl)
    return PasscodeLockLoomLibrary.make(lock, environment: environment, onUnlock: onUnlock)
}

enum PasscodeLockLoomLibrary {
    static let meta: [String: Value] = ["fullScreen": .bool(true), "priority": .string("supreme")]

    static func make(_ lock: PasscodeLock, environment: LoomUIEnvironment, onUnlock: @escaping () -> Void) -> ModalViewController? {
        PasscodeLoomScreens.ensureRegistered()
        return LoomScreens.modal(
            "passcode.coldstart",
            environment: environment,
            native: ["lock": lock],
            onResult: { result in
                if result == .bool(true) {
                    onUnlock()
                }
            }
        )
    }
}

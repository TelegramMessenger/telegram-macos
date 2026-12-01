import TGUIKit
import Localization

public func callActionBlockedByPasscodeLock(_ window: Window?) -> Bool {
    guard PhoneCallUIHooks.isInstalled, PhoneCallUIHooks.shared.isPasscodeLocked() else {
        return false
    }
    if let window {
        showModalText(for: window, text: strings().uiControlActionsTelegramIsLockedWithAPasscode)
    }
    return true
}

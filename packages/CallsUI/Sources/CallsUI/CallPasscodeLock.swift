import NoticeModals
import Localization
import TGUIKit

public func callActionBlockedByPasscodeLock(_ window: Window?) -> Bool {
    guard PhoneCallUIHooks.isInstalled, PhoneCallUIHooks.shared.isPasscodeLocked() else { return false }
    if let window {
        showCallTextNotice(for: window, text: L.uiControlActions.telegramIsLockedWithAPasscode)
    }
    return true
}

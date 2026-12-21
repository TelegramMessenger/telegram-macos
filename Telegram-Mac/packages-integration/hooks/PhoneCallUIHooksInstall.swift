import CallsUI
import TelegramCallsCore
import GroupCallScreenUI

extension SharedAccountContext: PhoneCallScreenHost {}

func installPhoneCallUIHooks() {
    PhoneCallUIHooks.install(PhoneCallUIHooks(getCrossAccountCallSession: { sharedContext in
        return sharedContext.concrete.getCrossAccountCallSession()
    }, getCrossAccountGroupCall: { sharedContext in
        return sharedContext.concrete.getCrossAccountGroupCall()
    }, groupCallMinFullScreenSize: {
        return GroupCallTheme.minFullScreenSize
    }, applyGroupCallResult: { sharedContext, callContext in
        guard let callContext = callContext as? GroupCallContext else {
            return
        }
        applyGroupCallResult(sharedContext.concrete, callContext)
    }, isPasscodeLocked: {
        appDelegate?.sharedApplicationContextValue?.notificationManager._lockedValue.passcodeLock ?? false
    }))
}

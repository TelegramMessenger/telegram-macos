import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import CallsUI
import PrivateCallScreen
import TelegramCallsCore
import GroupCallScreenUI

extension SharedAccountContext: PhoneCallScreenHost {

}

func installPhoneCallUIHooks() {
    PhoneCallUIHooks.install(PhoneCallUIHooks(callScreenHost: { sharedContext in
        return sharedContext.concrete
    }, getCrossAccountCallSession: { sharedContext in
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
        appDelegate?.isPasscodeLockedValue() ?? false
    }))
}
